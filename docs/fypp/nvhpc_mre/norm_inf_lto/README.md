# Reproductor (b): con LTO de dispositivo, nvfortran 26.9 calcula mal ‖A‖∞ al final de una inversa 9×9

Reproductor para un posible reporte a NVIDIA (no enviado). Sin MUSCLE: Fortran + OpenMP offload. Medido el 2026-11-30; en MUSCLE se rodea (D-057).

## Entorno

- nvfortran 26.9-0 (HPC SDK 26.9), CUDA 13.3 (ptxas V13.3.73), driver 595.99.02.
- GPU NVIDIA GeForce RTX 5060 (cc120), Linux x86-64 (kernel 7.0.0-44).
- Con LTO de dispositivo (`-gpu=cc120,lto`); sin LTO (`-gpu=cc120`) no pasa.

## Síntoma

`inv99(A, AINV, KAPPA)` (archivo aparte) invierte una matriz 9×9 por LU con pivoteo parcial (orden de LAPACK getrf +
getri) y al final calcula `KAPPA = norm_inf(A) * norm_inf(AINV)` (‖·‖∞ = mayor suma por fila de |a(i,j)|). En el kernel,
**antes** de la llamada se calcula `sum(abs(a))` y **después** `maxval(abs(a))` de la misma matriz. Con LTO de
dispositivo, en la GPU la inversa sale bit a bit igual a la del host, pero `KAPPA` sale mal en 8 a 22 de 32 puntos
(error relativo hasta 5e-2 en la forma mínima, 1.3e-1 en la grande): el factor ‖A‖∞ que implica no es ninguna suma
por fila ni por columna de A. Determinista para un binario dado.

## Archivos

Forma mínima (2 archivos):

| Archivo | Qué es |
|---|---|
| `rbm_inv.F90` | módulo `rbm_inv`: `norm_inf`, `inv99` (banderas de biblioteca) |
| `rbm_main.F90` | kernel `point` (`sum(abs(a))`, `inv99`, `maxval(abs(a))`) y driver: 32 matrices diagonal dominantes (Park-Miller en (-1/4, 1/4) + 2 en la diagonal), GPU frente a host |
| `run_rbm.sh` | compila (`build`, CPU) y corre (`run`, GPU) las variantes; `LIBF`/`MAINF` cambian las banderas |
| `flags_rbm.sh` | la variante bug con otros juegos de banderas |

La forma grande (copia sin MUSCLE del test `tensor_target_4O_3D_sp`, punto de partida de la reducción) y un primer
borrador que **no** reproducía (kernel sólo con `sum` + inversa) no se incluyen; la reducción se resume abajo.

Banderas (las de la biblioteca y los tests de MUSCLE):

```
rbm_inv.F90:  nvfortran -c -O3 -mp=gpu -cpp -mp -fPIC -Munixlogical -Mnovect -Kieee -gpu=cc120,lto
rbm_main.F90: nvfortran -c -Mnoinline -mp=gpu -mp -O3 -Munixlogical -Mnovect -Kieee -cpp -gpu=cc120,lto
enlace:       nvfortran -mp=gpu -gpu=cc120,lto rbm_main.o rbm_inv.o
```

## Resultados (hecho; RTX 5060; `out/rbm2.txt`, `out/rbm_flags.txt`)

Forma mínima:

| Variante | Cambio | κ mal (de 32) | máx. error rel. | inversa GPU − host |
|---|---|---|---|---|
| bug | — | 10 | 5.1e-2 | 0 |
| fix (control) | `-DFIX`: `norm_inf(A)` al principio de `inv99` | 0 | 0 | 0 |
| nolto (control) | `-gpu=cc120` | 0 | 0 | 0 |
| nosum (control) | sin `sum(abs(a))` antes | 0 | 0 | 0 |
| nomax (control) | sin `maxval(abs(a))` después | 0 | 0 | 0 |
| explicit | `norm_inf` con `A(9,9)` en vez de `A(:,:)` | 8 | 4.7e-2 | 0 |
| nogetri | sólo la LU (sin inv(U) ni el despeje) | 0 | 0 | 0 |
| nolu | `AINV = A` (sin LU) | 0 | 0 | 0 |

Ejemplo (bug, punto 7): κ GPU 2.734835 frente a host 2.882137; el ‖A‖∞ implícito en el κ de la GPU es 3.225391, el
verdadero 3.399114.

Banderas (variante bug frente a fix, `flags_rbm.sh`): `-O3 -mp=gpu` a secas: 1 de 32 mal (2.6e-2); `-O2` y `-O1`: 0;
`-O3 -Munixlogical -Mnovect -Kieee` sin `-Mnoinline`: 10 de 32 (igual que con las banderas de MUSCLE). `-Mnoinline` no
influye.

Reducción desde la forma grande (no incluida; κ mal de 32; cada paso acumula los anteriores salvo donde se dice):
copia completa 20 (con `FIX` 0, sin LTO 0, sin `norm` antes 0); por separado: sin `convert_2sym` 22, sin
`omp_is_initial_device` 20, objetos en vez de `librb.a` 20, sin `is_approx` 6. Acumulado: sin `convert_2sym` ni
`omp_is_initial_device` 22 (s1); y sin `is_approx` 0 (s5: hace falta una reducción después); en cambio, sin las pruebas
de pivote (`-DSIMPLE`) y llamando directo a la inversa sin el envoltorio de tipo 7 (s6); `sum` escrita en el kernel en
vez de llamar a `norm` 7 (t1); sólo `is_approx(a, a)` o sólo `is_approx(a, a_inv)` 12 (t2, t3); `is_approx` sin
máscaras 8 (t4) u 11 (u1); `is_approx` reemplazado por `maxval(abs(a))` en el kernel 11 (u2) → forma mínima.

## Resumen para el reporte

- Esperado: el κ de la GPU igual al del host salvo redondeo (la inversa lo es bit a bit).
- Real: con `-gpu=cc120,lto` y `-O3`, `norm_inf(A)` evaluada al final de `inv99` (después de la LU y la inversión, que
  no modifican `A`, `intent(in)`) da un valor que no es ninguna suma de filas de `A` cuando el llamador calcula
  `sum(abs(a))` antes de la llamada y `maxval(abs(a))` después. Calcularla al principio de `inv99`, quitar cualquiera
  de las dos reducciones del llamador, no usar LTO o bajar a `-O2` lo evita.
- Cómo correrlo: `bash run_rbm.sh build && bash run_rbm.sh run` (o `all`).

## Código generado (hecho, sin análisis fino)

Con LTO todo `inv99` queda expandido en el único kernel (`nvkernel_MAIN__F1L56_2_`, ~4000 instrucciones SASS en bug y
en fix) y las matrices viven en memoria local: bug LDL 1145 / STL 642, fix LDL 1162 / STL 637; el resto de la mezcla
es igual (FADD con |x| 242, FMNMX 3, FSETP 128, MUFU.RCP 7). No se ubicó en el SASS la suma que sale mal.

## Hipótesis (sin comprobar)

- El LTO de dispositivo expande `inv99` en el kernel y reutiliza para `norm_inf(A)` valores de `|a(i,j)|` (o sumas
  parciales) cargados para `sum(abs(a))`/`maxval(abs(a))` del llamador, con un error de alias o de orden (p. ej. los
  toma de registros o de memoria local que la LU ya sobrescribió en la copia `AINV`). No se miró el PTX/SASS del
  binario LTO (el enlace LTO no deja PTX intermedio con `-gpu=keep`; se puede intentar con `cuobjdump -sass`).
