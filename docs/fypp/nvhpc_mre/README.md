# Reproductores de errores de nvfortran 26.9

Reproductores autocontenidos (Fortran, OpenMP offload en los dos primeros; sin la librería) de tres errores
de nvfortran 26.9 encontrados al llevar MUSCLE a la GPU NVIDIA (RTX 5060, cc120; D-057). Ninguno se reportó a NVIDIA
todavía; cada carpeta tiene su informe (en español) con síntoma, variantes de control, código generado y banderas. En la librería
los tres están rodeados (D-057, `PROBLEMAS.md`); el resto de los errores de nvfortran de esa decisión no tiene reproductor
aparte.

| Carpeta | Error | Cuándo | Rodeo en MUSCLE |
|---|---|---|---|
| `amax/` | Una local asignada con un intrínseco reductor (`maxval`, `minval`, `sum`) cuyo único uso es pasarse por referencia no se calcula: el llamado lee memoria local sin inicializar. La falla ya está en el IR del front end a `-O0` | Sin LTO de dispositivo, en todos los niveles de optimización; también con OpenACC | `fp_exponent(maxval(abs(x)))` como expresión en `spectral_decomposition` |
| `norm_inf_lto/` | ‖A‖∞ evaluada al final de una inversa 9×9 da un valor que no es ninguna suma de filas de A cuando el llamador calcula `sum(abs(a))` antes y `maxval(abs(a))` después; la inversa sale bien | Con LTO de dispositivo (`-gpu=cc120,lto`) y `-O3` | ‖A‖∞ antes de la factorización en `M99INV` |
| `t_reuse/` | Un temporal reutilizado como argumento de dos llamadas incrustadas cuyos resultados se suman: la segunda escritura se adelanta sobre el primer uso (errores O(1)). En el código de host; no necesita GPU | Desde `-O2` | Un segundo temporal (`tq` en `yield_hess_apply_yld2004p_3D`) |

## Cómo correrlos

Necesitan el HPC SDK de NVIDIA (se usó 26.9, CUDA 13.3) y una GPU NVIDIA; los scripts fijan la ruta del SDK en
`/opt/nvidia/hpc_sdk/Linux_x86_64/26.9` y la arquitectura `cc120` (cambiarlas si hace falta). Cada script compila en
subcarpetas `build_*` junto a él:

```bash
bash amax/run_min.sh all          # todas las variantes; build sólo compila (CPU), run sólo corre (GPU)
bash amax/opt_min.sh              # PTX de kexp con cada nivel de optimización (sin GPU)
bash norm_inf_lto/run_rbm.sh all
bash norm_inf_lto/flags_rbm.sh    # la variante con el error con otros juegos de banderas
bash t_reuse/run.sh "$PWD/t_reuse" # CPU: nvfortran, ifx y gfortran (compila en una carpeta temporal)
```

Las salidas medidas están en `*/out/`; `amax/evid/` guarda el PTX, el SASS y el IR del front end de la rutina afectada.
