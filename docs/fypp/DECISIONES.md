# Registro de decisiones (migración FYPP)

Formato: cada decisión tiene estado (**Propuesta**, **Aceptada**, **Reemplazada por D-xxx**),
contexto, decisión, alternativas descartadas y consecuencias. Las decisiones aceptadas son
vinculantes para Claude; las propuestas deben confirmarse con el usuario antes de implementar
algo que dependa de ellas.

---

## D-001 — FYPP como generador único
**Estado:** Aceptada (2026-10-28, implementada en la Fase 0)
**Contexto:** Se necesita generar variantes por kind y dimensión. El proyecto ya usa `-cpp`.
**Decisión:** Usar FYPP (Python, mismo enfoque que fortran-lang/stdlib). Los `.f90`
generados viven en el build, no en git. `cpp` sólo para flags de compilación (`USE_MKL`,
`ENABLE_UDTIO`) mientras existan.
**Alternativas:** macros `cpp` + `include` (limitadas, sin bucles); PDTs (ver D-002);
generar con script Python propio (reinventar FYPP).
**Consecuencias:** FYPP pasa a ser dependencia de build.

## D-002 — Un tipo por kind con sufijo `_sp`/`_dp`
**Estado:** Aceptada (2026-10-29, implementada en el piloto de la Fase 2)
**Contexto:** Fortran no tiene genéricos de tipo; los PDT (`type :: t(k)`) tienen bugs en
gfortran y soporte incierto en compiladores GPU.
**Decisión:** Tipos concretos `ten_3D2Osym_sp` / `ten_3D2Osym_dp`, procedimientos con sufijo,
genéricos que agrupan ambos.
**Consecuencias:** Más símbolos; resolución de genéricos por kind; sin coste en tiempo de ejecución.

## D-003 — Nombres históricos = doble precisión
**Estado:** Aceptada (2026-10-29, implementada en el piloto de la Fase 2; mecanismo en D-011; modificada por D-047: los
alias sólo existen en un build con dp)
**Decisión:** `muscle_tensors` re-exporta `ten_3D2Osym => ten_3D2Osym_dp` (y así para
todos los tipos). Tests y código de usuario existentes compilan sin cambios.

## D-004 — Conservar layouts; unificar 2D/3D con metadatos
**Estado:** Propuesta
**Contexto:** Los tipos 2D tienen órdenes de almacenamiento propios (p.ej. `ten_2D4O3sym`
con 10 componentes en orden `xxxx,yyyy,zzzz,xyxy,xxyy,yyzz,zzxy,xxzz,yyxy,xxxy`).
**Decisión:** Los layouts se describen en `tools/fypp/muscle_meta.py` copiados del código
actual; las plantillas generan código para cualquier layout. Cambiar un layout es una
decisión aparte.

## D-005 — Objetivo GPU
**Estado:** Aceptada (2026-10-25, decisión del usuario)
**Decisión:** OpenMP offload estándar. Primero gfortran (`-foffload=nvptx-none`,
`amdgcn-amdhsa`), después ifx (`-fopenmp-targets=spir64`). Objetivo: NVIDIA, AMD e Intel
con la misma fuente. La macro `@:DEVICE()` emite `!$omp declare target`.
**Descartadas:** OpenACC/nvfortran y CUDA Fortran (atados a un vendor). nvfortran como compilador de OpenMP estándar
es otra cosa: soportado desde D-057.
**Consecuencias:** sólo características de OpenMP soportadas por los tres backends; el
prototipo de la Fase 2 debe validar tipos derivados con operadores sobrecargados en
offload con gfortran. gfortran 15.2 de la máquina tiene offload configurado, pero faltan
los paquetes de backend (`gcc-15-offload-nvptx`, `gcc-15-offload-amdgcn`).

## D-005b — Todo en simple y doble precisión
**Estado:** Aceptada (2026-10-25, decisión del usuario)
**Decisión:** tensores, math, modelos y solvers se generan para `sp` y `dp`.

## D-006 — Estrategia de despacho estático
**Estado:** Propuesta
**Decisión:** (a) Unión etiquetada por familia de modelo (`integer :: id` + parámetros en
array fijo) con `select case` **generado** desde un registro FYPP; (b) monomorfización
opcional de solvers para combinaciones declaradas. La API OO actual queda como fachada CPU.
**Alternativas:** mantener `class`/`deferred` (no compila para GPU); monomorfizar todo
(explosión combinatoria elasticidad × fluencia × endurecimiento × kind × dim).
**Nota (2026-10-25, experimento con gfortran 15.2 -O3):** con `id` en tiempo de ejecución,
gfortran inlinea el dispatcher y los modelos y hace *loop unswitching*: el `select case` se
evalúa una vez fuera del bucle y genera un bucle vectorizado por modelo (más tamaño de código).
Con `id` constante (instancia monomorfizada) el `select case` desaparece. Ambas cosas
dependen de heurísticas de inlining, así que **el `select case` se coloca en el nivel más
externo posible** (una vez por material/bloque de puntos, antes del Newton), y por debajo
todo es monomórfico. Verificar en Fase 7 con `-fopt-info-optimized` y en el build de offload.
**Límite a la monomorfización (2026-10-25):** monomorfizar todas las combinaciones explota
(p.ej. solver viscoplástico: 6 criterios × 6 leyes vp × 4 endurecimientos × 2 kinds × 2 dims
= 576 instancias). Regla: se monomorfiza sólo el eje caro (criterio de fluencia) junto con
kind y dim (inevitables); endurecimiento y leyes viscoplásticas (escalares) van por
`select case`. Opción CMake `MUSCLE_MODELS` para compilar sólo los modelos que se usan, y CI
que compile la matriz completa. Riesgos a vigilar: tiempo de compilación, tamaño de la
imagen de offload (JIT de PTX/SPIR-V al primer lanzamiento), nombres ≤ 63 caracteres.
**En GPU (2026-10-28):** un kernel con todos los criterios en un `select case` reserva los
registros de la rama más cara (p.ej. Yld2004) para todos los hilos, lo que baja la
ocupación incluso para von Mises y puede provocar *spills* a memoria local. Por eso el
`select case` del criterio se hace **en el host**, fuera de la región `target`, y lanza un
kernel monomorfizado por criterio (cada uno con su propio consumo de registros). Dentro
del kernel sólo quedan `select case` de leyes escalares (endurecimiento, vp). Los
parámetros de material viven en un array `mats(nmat)` mapeado explícitamente una vez
(`target enter data map(to: ...)`) y se pasan por referencia: nunca copia local ni
`firstprivate` por hilo. Los puntos se agrupan por material para evitar divergencia.
Medir registros/spills por kernel en Fase 8 (`ptxas -v` en NVIDIA; metadatos `.amdhsa_*`
en AMD).

## D-007 — Cómo se escribe un modelo (y qué pasa con la API OO)
**Estado:** Aceptada (2026-10-28) en cuanto al contrato de modelo y al retiro de la OO. Sin fachada
OO: los pocos usuarios externos se reescriben contra la nueva API. Las uniones (punto 3)
quedan como opcionales, ver D-008.
**Contexto:** Hoy la OO resuelve dos cosas con el mismo mecanismo (`type, abstract` +
`deferred`): (1) *cómo se escribe* un modelo (extender `Base_yield_critera` e implementar
`stress_eq`) y (2) *cómo lo llama* el solver (despacho dinámico por vtable). (1) es cómodo;
(2) impide el offload portable y la inlining entre solver, modelo y tensores.
**Decisión propuesta:** separar ambas cosas.
1. **Contrato de modelo** (para quien escribe un modelo): un módulo con un `type` de
   parámetros y procedimientos de nombre fijo (`stress_eq`, opcionales `dstress_eq`,
   `ddstress_eq`), escritos con nombres cortos `real(wp)`, `type(sym2)`, `type(sym4)`.
   Una macro FYPP (`#:call yield_model(...)`) instancia el cuerpo para cada kind (y dim),
   inyecta los `use ... only: sym2 => ten_3D2Osym_dp, ...`, añade `@:DEVICE()` y genera
   las derivadas numéricas que falten. El autor no ve sufijos ni `${k}$`.
2. **Registro**: una línea por modelo (`YIELD_MODELS = [..., 'hill48']`).
3. **Despacho generado**: `type :: yield_criterion_${k}$` (unión etiquetada con un
   componente por modelo + `id`) y genéricos `stress_eq(y, s)`, `dstress_eq(y, s)` con
   `select case` generado. Los solvers se escriben una vez contra la unión; las
   combinaciones calientes se pueden monomorfizar (D-006).
4. **API de usuario**: tipos concretos con constructores y procedimientos genéricos
   libres: `y = hill48(F=..., G=...)`, `f = stress_eq(y, s)`,
   `call return_map(solver, y, h, strain, data)`. **Corrección (2026-10-25):** no se
   puede usar la sintaxis `obj%metodo()` con `type`: Fortran exige que el argumento
   *passed-object* de un type-bound procedure sea `class(...)` (gfortran: "Non-polymorphic
   passed-object dummy argument"), y los tipos `sequence`/`bind(c)` no admiten type-bound
   procedures. En kernels se usan genéricos libres; `obj%metodo()` sólo en la fachada CPU.
5. **Tipos abstractos actuales** (`Base_*`): se retiran como mecanismo de extensión. Sólo
   se mantiene una fachada de compatibilidad si hay código externo (UMAT) que los usa,
   marcada como obsoleta, y se elimina al final (Fase 9).
**Alternativas:** (a) mantener OO completa en paralelo a la versión estática — doble
mantenimiento y dos caminos de resultados; (b) eliminar todo rastro de "objetos" — más
simple internamente pero peor ergonomía para el usuario.
**Consecuencias:** añadir un modelo exige recompilar la librería (una línea de registro);
no se puede extender desde fuera sin recompilar. Coste en ejecución: un `select case` por
llamada, uniforme por material (sin divergencia en GPU), o cero si se monomorfiza.

## D-008 — Materiales declarados + API por lotes residente en GPU
**Estado:** Aceptada (2026-10-28, decisión del usuario)
**Contexto:** el caso de uso principal es un esquema FFT → modelo constitutivo → iFFT con
todos los datos residentes en la GPU (sin transferencias host↔device salvo escalares de
control). Hay pocos usuarios externos de la API OO y se reescribirán.
**Decisión:**
1. **Kernel por material (prioridad):** el usuario declara combinaciones en un registro
   (`MATERIALS`, archivo Python pasado con `-DMUSCLE_MATERIALS=...`): criterio, endurecimiento,
   ley vp, elasticidad y solver. FYPP genera un módulo por material reutilizando un único
   cuerpo de solver; la variación entre materiales es sólo de `use ..., only: yield_f => stress_eq`
   (renombre). Sin `select case` en el kernel; `NSTATE` conocido en compilación.
2. **API por lotes sobre datos ya en GPU:** `muscle_update_<mat>(params, eps, state, sig, status)`
   con arrays en layout SoA (`eps(npts, 6)`); dentro del kernel cada hilo carga a tensores
   locales. La librería no hace `map(tofrom)`: usa `map(present: ...)`/direcciones de
   dispositivo. Multifase = un kernel por material sobre la lista de índices de su fase.
3. **Adaptadores UMAT** (LS-DYNA/ANSYS) generados por material sobre la misma API.
4. **Uniones etiquetadas (D-006/D-007 punto 3):** opcionales y posteriores, sólo si se
   necesita elegir el modelo en tiempo de ejecución.
5. **Sin fachada OO.**
**Condición previa:** firmas unificadas por familia (fluencia, endurecimiento, vp,
elasticidad) antes de la Fase 7.
**Consecuencias:** cambiar la combinación de modelos exige recompilar (los parámetros no);
compilación lineal en nº de materiales; CI con un registro de prueba que cubre cada modelo
al menos una vez. La FFT (cuFFT/rocFFT/oneMKL) queda fuera de MUSCLE, pero la API debe
aceptar punteros de dispositivo.

## D-009 — Marcadores de línea y preprocesado de los `.f90` generados
**Estado:** Aceptada (2026-10-28, Fase 0)
**Contexto:** con `--line-numbering`, los formatos `cpp` y `gfortran5` de fypp producen el
aviso "linemarker ignored due to incorrect nesting" en el paso de preprocesado separado que
CMake usa para Fortran (los marcadores de `#:include` llevan flags de anidamiento).
**Decisión:** fypp siempre con `--line-numbering --line-marker-format=std` (`#line`), en
todas las configuraciones (el comando no depende de la configuración, así los generadores
multi-config comparten el `.f90`; errores y cobertura apuntan al `.fypp`). Los `.f90`
generados se compilan con `Fortran_PREPROCESS ON`. Las plantillas no usan directivas `cpp`:
los interruptores de build (`USE_MKL`, `ENABLE_UDTIO`) llegan a fypp vía
`MUSCLE_FYPP_DEFINES` y se prueban con `#:if defined(...)` (el lint lo comprueba).
**Pendiente:** verificar `#line` con ifx/IntelLLVM (`-fpp`) cuando esté instalado. *(2026-10-30:
ifx 2026.2 acepta los marcadores en todos los módulos generados; falta comprobar que los errores
apunten al `.fypp`.)*

## D-010 — Constantes por kind de la Fase 1
**Estado:** Aceptada (2026-10-28, Fase 1)
**Decisión:**
- `TOL_APPROX_sp = 1e-5` (~84 ulp) y `TOL_APPROX_dp = 1e-12` (histórico) en `muscle_kinds`:
  tolerancia relativa por defecto de `.approx.` y de `check_approx`. `EPS_ABS_<k> = 1e-30`
  (cota inferior de la escala, normal en ambos kinds).
- `ADJ_KAPPA_MAX_sp = ADJ_KAPPA_MAX_dp = 1e3`: medido con 30k matrices aleatorias 3x3/4x4 por
  kind, el adjunto en sp degrada igual que en dp en unidades de κ·ε.
- `QUIET_NAN` (sin argumentos) sólo puede ser genérico de un específico: es el `dp`; las
  plantillas llaman `QUIET_NAN_<k>`.
**Resuelto en D-011:** `is_approx` usa `1.0e-12_dp` (antes literal real32 ≈9.9999998e-13).
**Resuelto (2026-10-30, decisión del usuario):** tolerancia por defecto de `4O2sym`: `1e-8` en dp
(se mantiene) y `1e-4` en sp (10× la base sp), a validar midiendo errores reales de 4O2sym en sp;
se pasa con `tol_default` de `TENSOR_COMMON_PROCEDURES` (D-012).

## D-011 — Patrón de las plantillas de tipos (piloto 2Osym)
*(Enmendada por D-012: código común en macros.)*
**Estado:** Aceptada (2026-10-29, punto de control de la Fase 2 con el usuario; incluye los
cambios de comportamiento listados abajo)
**Decisión:** lo que copiarán los demás tipos (Fase 3) y operadores (Fase 4):
1. **Un módulo por familia** (`muscle_tensor_2osym`) con todas las dims × kinds de esa familia,
   generado desde `layout(familia, dim)`. Lo que es genuinamente distinto por dimensión y
   cuyos bits importan (`square`, `det`) se escribe explícito en `#:if d == ...`.
2. **Operaciones como procedimientos libres con `type`** marcados `@:DEVICE()`; genéricos
   públicos del módulo de familia (`norm`, `det`, `square`, `is_approx`, `inverse`, operadores).
   Los genéricos con nombre de función **no** se re-exportan en `muscle_tensors` (evita chocar
   con variables `norm`/`det` del usuario); los kernels los importan del módulo de familia
   (`use muscle_tensor_2osym, only: norm, det`). **Decisión del usuario (2026-10-29):** esto
   ahora, y al terminar las familias (Fase 3–4) se crea `muscle_tensor_functions`, que reúne las
   funciones libres de todas las familias en un solo `use` (fuera de `muscle_tensors`). Hecho
   2026-10-30: `src/tensors/muscle_tensor_functions.f90`.
3. **Type-bound procedures = envoltorios `*_tbp` con `class`** (Fortran exige `class` en el
   passed-object), sólo para la API histórica; `init` y accesores (`%xx()`) sólo existen así.
   Ningún operador ni kernel llama a un procedimiento con `class` (con `class` gfortran pasa
   un contenedor con puntero a vtab). `tools/check.sh` lo verifica (reglas `oop`, `device`).
4. **Nombres específicos:** operación + tipos + kind al final, una vez:
   `ddot_3D2Osym_3D2Osym_dp`, `mul_3D2Osym_real_dp`; listas con la macro `specifics()`.
5. **Compatibilidad:** `muscle_tensor_3d2osym` / `muscle_tensor_2d2osym` (`.f90`) re-exportan
   `ten_3D2Osym => ten_3D2Osym_dp` y los operadores; se borran en la Fase 4, cuando los
   operadores usen el módulo de familia. `muscle_tensors` (`.fypp`) exporta además `_sp/_dp`.
   (Hecho en la Fase 4, commit dcf55c1: la fachada da los alias dp directamente.)
6. **Salida formateada (UDTIO)** en `muscle_tensor_io` (host-only), generada del layout; opción
   CMake `MUSCLE_UDTIO=AUTO|ON|OFF` y `tools/check.sh` compila el camino `ON`.
**Cambios de comportamiento (verificados bit a bit, 200k entradas/operación, -O0/-O2/-O3):**
- `is_approx`/`.approx.`: umbral `1.0e-12_dp` y `EPS_ABS = 1.0e-30_dp` (antes literales real32);
  sólo cambia el veredicto en el borde exacto del umbral (aprobado por el usuario).
- Inversa 3D: la diagonal ya no pasa por `0.5*(x + x)`: idéntica salvo |x_ii| > huge/2, donde
  antes daba Inf y ahora el valor correcto (como ya hacía la 2D).
- UDTIO 3D modo lista: orden de almacenamiento (`… xy, yz, xz`); antes `… xy, xz, yz`.
- (Fase 3, decisión del usuario 2026-10-29) El umbral `1.0e-12_dp` aplica a todas las familias.
  UDTIO de `ten_3D2O` en modo matriz: las tres filas en `ES` (el original imprimía las filas 2–3
  con `F`, errata). `4O3sym` gana salida formateada (no tenía): lista = componentes en orden de
  almacenamiento, matriz = matriz de Voigt simétrica \(C_{IJ}\) (6x6 / 4x4, componentes
  tensoriales); igual que el resto, sólo con `ENABLE_UDTIO` (`MUSCLE_UDTIO`) por el bug de gfortran.
- (Fase 3, tanda 2, 2026-10-30) 4O2sym: umbral por defecto `1.0e-8_dp` (antes literal real32 `1E-8`
  ≈9.99999994e-9) y `EPS_ABS_dp` (antes `1e-30` real32): sólo cambia el veredicto en el borde, como
  el `1e-12` de arriba. 4O2sym gana salida formateada (lista + matriz 6x6/4x4, decisión del usuario).
  4O conserva su salida histórica en cualquier modo (`IO_MATRIX_ONLY`); única diferencia: el 3D
  ahora rellena `iomsg` al fallar (el 2D ya lo hacía). API nueva: genéricos libres `norm`,
  `is_approx`, `convert_3sym` (4O2sym) y `norm`, `is_approx`, `convert_2sym` (4O), más las
  variantes `sp`. Explícito por dimensión (bits): orden de suma de `norm` en 4O2sym (por filas en
  3D, por columnas en 2D, como los originales).
Resto de operaciones: idénticas bit a bit. Benchmark `closest_point` Release: sin cambio.

**Evidencia (2026-11-11, experimento del usuario):** ¿sirve un procedimiento ligado al tipo en una región `target` si
se llama desde una variable `type(t)` del mismo tipo? Programa aislado con función libre, método del mismo tipo (también
`non_overridable`), método heredado y sobrescrito de un tipo extendido, y despacho dinámico real (`class(t)` decidido en
ejecución), dentro de `!$omp target teams distribute parallel do`:

| Caso | ifx → Intel UHD 770, sp | ifx, dp emulado | gfortran 15.2 → NVPTX / AMDGCN (sólo build: no hay GPU) |
|---|---|---|---|
| Función libre con `type(t)` | funciona | funciona | enlaza |
| Método del mismo tipo (y `non_overridable`) | funciona | funciona (programa mínimo) | **no enlaza con `-O0`**; enlaza con `-O2` |
| Heredado / sobrescrito en tipo extendido | funciona | el JIT no termina (> 240 s) | no enlaza con `-O0` |
| Despacho dinámico | funciona | el JIT no termina | no enlaza con `-O0` |

Causa con gfortran: Fortran exige `class(t)` en el argumento del método aunque se llame con `type(t)`, y gfortran le
pasa un contenedor con puntero a la tabla de métodos: «variable '__vtab_min_m_T' has been referenced in offloaded code
but hasn't been marked to be included in the offloaded code». La tabla la genera el compilador y no se puede marcar
`declare target`; con `-O2` la referencia desaparece por optimización (dependería del nivel de optimización). ifx sí lo
soporta. **La regla se mantiene** (los kernels sólo llaman funciones libres; los `%metodo()` son API histórica de host)
mientras el proyecto apunte a NVIDIA y AMD con gfortran; revisarla si gfortran lo corrige o si se usara sólo ifx.
A raíz de esto, `is_identity` (antes privada de `muscle_kin_finite`) pasó a ser función libre de `2Osym` y `2O`
(exportada por `muscle_tensor_functions`, comparación exacta) con su envoltorio `%is_identity()`.

## D-012 — Enmienda a D-011: código común de las plantillas de tipo
**Estado:** Aceptada (2026-10-30; refactor pedido por el usuario como prioridad antes de la
segunda tanda de la Fase 3)
**Contexto:** tras migrar 2Osym, 2O y 4O3sym, ~145 líneas eran idénticas carácter a carácter
entre las tres plantillas, y la inversa de 4O3sym necesitaba `#:if d` sólo porque `M66INV` no
devolvía el número de condición y `M44INV` sí.
**Decisión:**
1. `include/muscle_tensor_common.fypp` con macros que generan lo común a toda familia:
   `TENSOR_COMMON_INTERFACES(F)`, `TENSOR_COMMON_PROCEDURES(d, F, k)` (assign, is_approx,
   approx, sum, sub, subU, mul ×2, div, inv), `TENSOR_COMMON_TBP(...)` (init_tbp, envoltorios
   `%op()`, is_approx_tbp) y `LOAD_MATRIX` (matriz desde `Layout.matrix()`). Se llaman con `$:`.
   En cada plantilla queda sólo lo específico de la familia (init2/set, fórmulas, escritura de la
   inversa).
2. Todas las inversas de `muscle_math_inverses` aceptan `KAPPA` opcional (`M55INV`, `M66INV`,
   `M99INV` lo calculan con `COND_INF` tras el LU, sólo si se pide); las plantillas pasan `cond`
   directamente y llaman siempre a la rutina específica por kind (`M66INV_${k}$`).
3. Los tests comparten helpers en `tests/common/`: `muscle_test_helpers` (generador, referencias
   dp, `record`), `check_scaled` en `muscle_test_utils` y macros de test por familia en
   `muscle_test_tensor_cases.fypp` (ver `.claude/rules/testing.md`). Inventario dinámico de checks:
   ninguno se pierde; mutaciones detectadas 74/78 (antes 73/78).
**Verificación:** resultados bit a bit idénticos a `eaee906` (20 000 casos × 12 tipos, todas las
operaciones, librería -O0/-O3 × programa -O0/-O2/-O3); mismos símbolos exportados.
**Consecuencia:** una familia nueva (4O2sym, 4O) sólo escribe lo específico; cambiar un criterio
común (p.ej. `is_approx`) se hace en un solo lugar.

## D-013 — Umbral adjunta/LU en precisión simple y tolerancia sp de 4O2sym
**Estado:** Aceptada (2026-10-30, decisión del usuario tras la tanda 2 de la Fase 3)
**Contexto:** el `test-builder` de 4O2sym midió que con `ADJ_KAPPA_MAX_sp = 1e3` la inversa por
adjunta en sp pierde precisión frente a LU para κ∞ entre 1e2 y 1e3 (contradiciendo la medición de
la Fase 1, D-010). Medición de confirmación (matrices aleatorias U·diag·Vᵀ, 2000 por banda de κ):
| κ∞ | 4x4 adjunta p99 / LU p99 | 3x3 adjunta p99 / LU p99 |
|---|---|---|
| 30–100 | 1.3e-6 / 6.6e-7 | 9.1e-7 / 6.8e-7 |
| 100–300 | 5.9e-6 / 1.7e-6 (3.5×) | 3.7e-6 / 1.7e-6 (2.1×) |
| 300–1000 | 3.5e-5 / 4.6e-6 (7.6×) | 1.8e-5 / 5.9e-6 (3.0×) |
**Decisión:**
1. `ADJ_KAPPA_MAX_sp = 1e2` (dp sigue en 1e3: sin cambios en dp). Afecta sólo a `M33INV_sp`/`M44INV_sp`.
2. La tolerancia por defecto de 4O2sym en sp se mantiene en 1e-4: adecuada hasta κ∞ ≈ 1e3
   (elasticidad hasta ν = 0.499, tangentes con endurecimiento moderado); para inversas peor
   condicionadas se documenta pasar `tol ≈ 2·κ∞·ε` explícito.

## D-014 — Identidades (`iden_*`) en simple y doble precisión
**Estado:** Aceptada (2026-10-30, decisiones del usuario antes de migrar las identidades)
**Contexto:** las identidades no dependen de la dimensión (valen para 2D y 3D) y las no escaladas
(`iden_2O`, `iden_4O3T`, `iden_4O4T`) no guardan ningún número.
**Decisión:**
1. Las identidades sin escalar siguen siendo **un único tipo sin kind** (`iden_2O`, ...): sirven
   para sp y dp; el kind del resultado lo fija el escalar (`2.0_sp * I` → `iden_2OS_sp`).
2. Las escaladas tienen una versión por kind (`iden_2OS_sp`, `iden_2OS_dp`, ...) y el nombre
   histórico es el dp (`iden_2OS => iden_2OS_dp`, D-003).
3. Las operaciones entre identidades sin escalar, que no tienen escalar que fije el kind:
   `I + I`, `I - I`, `-I` devuelven **`iden_2OS_dp`** (doble precisión), y `I * I` devuelve
   `iden_2O`, como hoy.
4. Salida formateada: la de `iden_2O`/`iden_2OS` se conserva (movida a `muscle_tensor_io`) y las de
   4º orden (`iden_4O3T(S)`, `iden_4O4T(S)`) **ganan** salida formateada; todo sólo con `ENABLE_UDTIO`.
5. (Tras migrar, decisión del usuario) Tolerancia de `.approx.` de las identidades escaladas:
   `1.0e-10_dp` (antes el literal real32 `1e-10` ≈ 1.00000001335e-10: sólo cambia el veredicto en el
   borde, como D-011) y `1.0e-5_sp`. El mensaje de error de la salida de `iden_2O`/`iden_2OS`, que
   decía `print_ten_3D2Osym` (errata), nombra ahora su propia rutina.

## D-015 — Organización y kinds de los operadores entre tipos (Fase 4)
**Estado:** Aceptada (2026-10-30, decisión del usuario al planificar la Fase 4)
**Contexto:** 6 módulos `.f90` (`muscle_tensor_ops_*`) con 222 procedimientos dp (119 en 3D, 103
en 2D: todos tienen su par en la otra dimensión salvo las 16 sumas/restas de dos identidades de 4º
orden, que devuelven siempre `ten_3D4O3sym`); casi todos combinan tensores con identidades.
**Decisión:**
1. Se conservan **6 módulos, uno por operación**, convertidos a `.fypp` y generados desde
   una tabla de pares por operador en `muscle_meta.py` × `DIMS` × `KINDS`. Alternativas descartadas:
   un único módulo (diff enorme, sin tandas paralelas) y operadores dentro del módulo de la familia
   del primer operando (ciclos de dependencias entre familias).
2. **Sin mezcla de kinds:** cada operador existe en sp y en dp con ambos operandos del mismo kind;
   `sp ⊗ dp` no compila (el usuario convierte explícitamente). Las identidades sin escalar se
   combinan con ambos kinds y las escaladas sólo con su kind (D-014).
3. El conjunto de interfaces dp generado debe contener al actual (script de inventario en `tools/`,
   comprobado por `check.sh`).
4. (Paso 2, decisión del usuario 2026-10-30) Se amplía D-014.3 a los módulos de operadores: **toda
   operación entre identidades sin escalar devuelve dp**, también con resultado tensorial
   (`iden_4O3T ± iden_4O4T` y espejos → `ten_3D4O3sym_dp`, 4 procedimientos sólo en dp; una versión
   sp tendría los mismos argumentos y haría ambiguo el genérico). En sp: `1.0_sp*iden_4O3T() + iden_4O4T()`.
   En la tabla: `OP_KINDLESS_KIND` de `muscle_meta.py`.
5. Las 16 sumas/restas de dos identidades de 4º orden existen sólo en 3D (como en el original).
6. (Paso 3, decisión del usuario 2026-10-30) Cambio de comportamiento aprobado: la diagonal de
   `a .tdotsym. b` en 3D se escribe `a_I*b_I` como en 2D, en vez de `0.5*(a_I*b_I + b_I*a_I)`.
   Mismos bits salvo cuando `a_I*b_I` > huge/2, donde la forma antigua daba `Inf`.
   Las plantillas son reescrituras completas (p.ej. 1886 → ~80 líneas): git no las reconoce como
   renombre y `git log --follow` se corta en el `.f90` original (su historia sigue en git).
7. Diferencia 2D/3D heredada que **se conserva** (cambiarla movería ~1 ulp en datos normales):
   en `.transform.` de `2Osym` la componente 33 en 2D es `(F33*F33)*S33`, como el original, y no
   `(F33*S33)*F33` como daría la regla general (`op_congruence`, regla de producto único).
8. (Tanda B, decisión del usuario 2026-10-30) **Cambio de comportamiento aprobado:** `.ddot.` se
   escribe con una sola regla en todos los kernels y dimensiones: suma sobre el índice Voigt
   contraído en orden ascendente, con el peso de corte sobre el factor del operando derecho,
   `x*(2*y)` (`op_weighted`). Antes: `4O3sym:2Osym` ponderaba `A*(2b)` en 3D y `2*(A*b)` en 2D;
   `4O2sym:2Osym` usaba `(2a)*b`; `4O3sym:4O3sym` era en 3D una suma en el orden de sympy y en 2D un
   `matmul` 4x4. Sólo `4O3sym:4O3sym` cambia bits con datos normales (≤ 1 ulp de la escala Σ|términos|; por
   componente hasta 32 ulp / 4e-15 relativo donde hay cancelación, dentro del 1e-14 de `testing.md`;
   golden actualizado sólo en esos 6 registros); las demás formas dan los mismos bits salvo
   subnormales o desborde de `2*x`. La validación pasa a ser contra la contracción de los tensores
   completos (3x3 / 3x3x3x3), con tolerancia por kind.
9. FMA: con `-mfma`/`-march=native` el compilador puede fusionar productos y sumas y cambiar el
   redondeo frente al golden. El proyecto no usa esos flags; la equivalencia bit a bit con el golden
   se garantiza sin FMA.

## D-016 — Math sin closures: alcance de la Fase 5
**Estado:** Aceptada (2026-10-31, decisiones del usuario al planificar la Fase 5)
**Contexto:** las diferencias finitas de `muscle_math_derivatives` reciben la función como
`procedure(...)`; las llaman 8 sitios de modelos y solvers con funciones internas que capturan
`self` (trampolines, no aptas para GPU), que sólo desaparecen al migrar los modelos (Fase 6). El
paso relativo dp es 1e-7 (escalar, 2O), 1e-6 (escalar de 2Osym) y 1e-4 (segunda derivada y
2Osym→2Osym), mínimo 1e-40 (1e-35 en 2Osym→2Osym).
**Decisión:**
1. **Convivencia hasta la Fase 6:** la Fase 5 añade macros FYPP de diferencias finitas que llaman
   directamente a la función concreta (sp/dp, `pure`, `@:DEVICE()`); la API con `procedure(...)`
   se conserva (sp/dp), marcada host-only, y se borra en la Fase 6 cuando los modelos usen las
   macros.
2. **Pasos por kind:** dp conserva exactamente los valores actuales (mismos bits); sp usa pasos
   derivados de ε_sp: ~ε^(1/3) (≈5e-3) en la primera derivada central, ~ε^(1/4) (≈2e-2) en la
   segunda, mínimo absoluto 1e-30. Constantes por kind en `muscle_kinds` (como D-010).
3. **Se conservan** las `derivative_escalar_tensor3x3*` de `muscle_math_operations` (migradas a
   sp/dp como API host-only) y la copia sin registrar `tests/test_muscle_math_operations.f90`.
4. (Decisión del usuario 2026-10-31, tras el paso 0) **Bug corregido en el paso 2:** con argumento
   nulo el paso mínimo absoluto 1e-40 (1e-35 en 2Osym→2Osym) hace que f(±paso) se redondee a f(0)
   y la derivada numérica sale 0 sin serlo (p.ej. `derivative2O` en el tensor cero). Regla elegida
   por el usuario (paso 2, 2026-10-31): `h = rel` si el argumento es exactamente 0, si no el paso
   histórico `h = max(|x|·rel, h_min)` (|x| = `abs` o la norma del tensor; `h_min` el mínimo
   histórico por kind: 1e-40 dp, 1e-35 en el jacobiano, 1e-30 sp), de modo que sólo cambia x = 0.
   **Revisión (cierre de la Fase 5, decisión del usuario 2026-10-31):** en x = 0 el paso de las
   primeras derivadas (`FD_DERIV`, `FD_GRAD`, `FD_JAC`) es `FD_STEP_ZERO_<k> = sqrt(ε_k)` (≈1.5e-8 dp,
   ≈3.5e-4 sp) en vez del paso relativo. Motivo: el paso en cero debe ser grande para que el
   redondeo no lo borre (error ~ε|f(0)|/h) y chico para no salir de la zona suave (en los return
   mappings, `derivative(wrapper, strain)` con `strain = 0` en el primer incremento: con el paso
   relativo 1e-4 la perturbación podía cruzar la fluencia y dar un tangente elastoplástico en cero;
   el histórico 1e-35 funcionaba sólo por coincidencia, porque σ(0) = 0 y es lineal). √ε da ~1e-8 de
   precisión y una perturbación de deformación despreciable. La segunda derivada (`FD_HESS`)
   conserva el paso relativo ~ε^(1/4) en x = 0 (con √ε el redondeo ε/h² sería de orden 1). En sp
   √ε ≈ 3.5e-4 puede acercarse a una deformación de fluencia: en la Fase 6 los return mappings deben
   pasar un paso explícito ligado al material (p.ej. una fracción de la deformación de fluencia) o
   usar el tangente consistente analítico, dejando la diferencia finita como respaldo. Se descartó `h = max(|x|·rel, rel)` porque
   cambiaba todo |x| < 1, incluidos los tangentes de los modelos (deformaciones ~1e-3, hasta 6e-3
   relativo), y un suelo `rel·√ε` porque en x = 0 deja un paso demasiado chico (error ~10%).
   **Cambio de comportamiento aprobado**, sólo para argumentos nulos; los registros golden
   afectados se actualizan documentados. Efecto en los modelos: las derivadas numéricas por defecto
   de `muscle_vp_base` (`ep`, `epd`) y `muscle_vp_overstress_base` (`ep`), evaluadas típicamente
   con `ep = 0`/`epd = 0` en el primer incremento plástico, pasan de 0 a la derivada real: cambia la
   respuesta de los modelos viscoplásticos en ese primer paso (ningún test de modelo lo fijaba).
   Limitación: un x no nulo pero diminuto conserva el paso histórico (y su imprecisión).
   Se extiende a `derivative_escalar_tensor3x3sym` (`muscle_math_operations_host`), cuyo paso es
   relativo a |f(x)|: pasa a ser relativo a |x| con el mínimo por kind (decisión del usuario,
   2026-10-31).
5. (Paso 1, decisión del usuario 2026-10-31) `eigenvals`: el umbral histórico `EPS=1e-10` era un
   literal real32 (1.0000000134e-10); pasa a `1.0e-10_dp` (**cambio aprobado**, sólo la franja
   (1e-10, 1.0000000134e-10]). En sp el umbral es 1e-9: es una guarda contra 0/0, no un compromiso
   de precisión (medido: error ≤ 2e-7 frente a ~3e-5 con 4e-5).
6. (Paso 1, decisión del usuario 2026-10-31) Derivadas espectrales: los umbrales `EPS_TOL` y
   `EPS_TOL_SECOND` (antes absolutos, en unidades de tensión²) pasan a ser **relativos a
   max(λ1², λ2², λ3²) en sp y dp** (no depende del orden de los autovalores), con los mismos valores por kind. **Cambio de comportamiento
   aprobado en dp** (igual para tensiones de orden 1; distinto para escalas lejanas de 1, donde el
   umbral absoluto era incorrecto: en sp daba |H| hasta 32 con autovalores repetidos y escala
   1000). `REPEATED_TOL` ya era relativo (1e-9 dp / 1e-4 sp). Ningún golden cambió (casos de
   orden 1).
7. Pasos de diferencias finitas por kind en `muscle_kinds` (D-016.2), compartidos por la API
   host-only y las macros del paso 2; los umbrales propios de un algoritmo (eigenvals, espectral)
   quedan locales en su plantilla. Paso adelantado sp ≈ √ε_sp (3e-4), con el mismo criterio que
   el 1e-8 ≈ √ε_dp histórico.
8. Patrón host-only: las rutinas que reciben `procedure(...)` viven en módulos `*_host`
   (`muscle_math_operations_host`, `muscle_math_derivatives_host`), re-exportados por el módulo de
   kernel, como `muscle_tensor_io`. Se borran en la Fase 6 (D-016.1).
9. Bits macro ↔ API host: en dp las macros de diferencias finitas dan los mismos bits que la API
   host sólo con las mismas opciones de compilación; si el compilador integra (inline) y vectoriza
   la función derivada, cambian los últimos bits (medido 4e-11 relativo con gfortran -O3). En la
   Fase 6, al pasar los modelos de `derivative(wrapper, …)` a las macros, la equivalencia se
   comprueba con tolerancia (no bit a bit).
10. (Paso 3, 2026-10-31; recomendación del revisor) Solver lineal
    pequeño `muscle_math_lu_solve`: `LU<n>SOLVE` (n = 2..9; el 1x1 es una división dentro de `lu_solve`; sp/dp, `pure` + `@:DEVICE()`) con la LU de
    `muscle_math_lu_inverse` compartida con `M<n>INV` (mismos bits verificados). En kernels se llama
    a `LU<n>SOLVE` con n fijo por la plantilla; el frente `lu_solve` (`select case` por tamaño) es
    una comodidad para host y tests (en dispositivo la rama 9x9 fijaría los registros, D-006).
    `KAPPA` opcional es κ∞ exacto (misma definición que en `M<n>INV`, sólo se paga si se pide); un
    estimador O(n²) sólo si el perfil de la Fase 7 lo pide. Contrato: pivote nulo o NaN → `OK_FLAG =
    .false.`, `x = 0`, `KAPPA = huge`; un tamaño inválido se reporta igual que una matriz singular
    (quien llama puede comprobar `size(A,1) <= LU_SOLVE_MAX_N`). `muscle_math_linsolvers` (Gauss,
    Gauss-Seidel, `mklsolve` con `sgesv`/`dgesv`) queda host-only en sp/dp.
11. (Paso 4, 2026-10-31) `spectral_decomposition` escala las filas de T − λI por una potencia de 2
    antes de los productos vectoriales (corrige en sp la pérdida de normalización con cortes
    ~1e-11). El escalado es exacto: dp da los mismos bits salvo cuando esas filas rozan el
    underflow/overflow (≲ 1e-154 o ≳ 1e154), donde el resultado pasa a ser correcto (cambio de
    comportamiento dp sólo en ese borde). (Nota 2026-11-12: desde D-032, K escala el desviador, no las
    filas.)

## D-017 — Fase 6: modelos con macro de contrato y adaptadores OO hasta la Fase 7
**Estado:** Aceptada (2026-10-31, decisiones del usuario al planificar la Fase 6)
**Contexto:** ~7800 líneas de modelos y solvers con despacho dinámico (`class(Base_*)`); los
solvers de return mapping se reescriben en la Fase 7 (materiales declarados, D-008).
**Decisión:**
1. **Adaptadores OO hasta la Fase 7:** cada modelo gana un `type` concreto de parámetros y
   funciones libres `pure` sp/dp (aptas para GPU). Los `Base_*` y las extensiones OO actuales
   quedan como adaptadores finos host-only que llaman a esas funciones, para que solvers, tests y
   UMAT sigan funcionando sin cambios; se borran en la Fase 7 al reescribir los solvers.
2. **Macro de contrato (D-007.1 confirmada):** un modelo se escribe en un archivo corto con
   nombres cortos (`real(wp)`, `type(sym2)`, ...); la macro de su familia (p.ej.
   `#:call hardening_model(...)`) instancia el cuerpo para cada kind (y dimensión cuando aplique),
   inyecta los `use`, los nombres `_<k>` y `@:DEVICE()`, y genera con las macros FD de la Fase 5
   las derivadas que el modelo no dé. Piloto: hardening bilinear (como el piloto de la Fase 2).
3. Golden dp de cada familia capturado contra el código OO original antes de tocarla
   (testing.md); el comportamiento dp no cambia salvo decisión registrada.
4. (Decisiones del usuario 2026-10-31, tras el golden de hardening) Se conservan tal cual, con mismos
   bits en dp, y se documentan: (a) Ludwik: `dstress_dep`/`ddstress_ddep` usan `ep + 1e-10` (no
   `ep`) como regularización en ep = 0 para n < 1 (no son las derivadas exactas de `stress`; en sp
   el offset se escala por kind); (b) Swift con `e0 = 0` (Hollomon): en ep = 0 las derivadas son
   ±Inf; se documenta que hace falta `e0 > 0` (validación opcional en el constructor del adaptador
   OO host).
   Implementación (familia hardening, 2026-10-31; decisión del usuario tras la revisión): Ludwik
   usa `LUDWIK_EP_OFFSET_<k>` = 1e-10 en **ambos** kinds (misma regularización en ep = 0, de modo
   que en la primera fluencia sp y dp se comportan igual y se pueden comparar en los solvers; la
   perturbación relativa de las derivadas es (1-n)·δ/ep: en sp ≤ ~1e-6 en ep = 1e-4 y nula por
   redondeo desde ep ≈ 1.7e-3). Se descartó 1e-14 en sp (derivadas exactas desde ep ≈ 2.4e-7, pero
   un módulo de endurecimiento en ep = 0 ~1600 veces mayor que en dp). Swift no valida `e0 > 0`
   porque tests existentes construyen con `e0 = 0` (sólo se documenta: con e0 = 0 las derivadas en
   ep = 0 son infinitas o NaN).
5. (Piloto hardening bilinear, decisiones del usuario 2026-10-31)
   (a) **Escala por familia en las diferencias finitas:** las macros FD aceptan una escala opcional,
       `h = rel·max(|x|, escala)`; hardening usa escala 1 (escala natural de la deformación
       plástica), de modo que con ep chico pero no nulo el paso no colapsa (σ_y(0) ≠ 0). Los demás
       usos no cambian. Se recomienda dar derivadas analíticas.
   (b) **Genéricos con prefijo de familia:** `hard_stress`, `hard_dstress_dep`, `hard_ddstress_ddep`
       (y análogos `vp_*`, `yield_*`, ...), iguales en todos los modelos de la familia (contrato
       D-007), sin choques entre familias ni con variables locales. Viven en el módulo de familia
       (`muscle_hard_laws`), generado desde el registro `HARDENING_MODELS` de `muscle_meta`.
   (c) **Adaptador OO en el mismo módulo del modelo**, generado por la macro con `oo_type` (un
       `*_host` aparte formaba un ciclo y los usuarios esperan el tipo OO en el módulo histórico):
       mismo patrón que los `*_tbp` de los tensores (D-011); se retira en la Fase 7 quitando
       `oo_type` (desviación aceptada de la letra de D-017.1).
   (d) `FD_DERIV2` (segunda derivada escalar centrada, paso `FD_STEP_CEN2`) se añade a
       `include/muscle_fd.fypp`.
6. (Revisión del piloto, decisiones del usuario 2026-10-31) **Enmienda a D-017.2 / D-007.1:**
   (a) **Patrón invertido:** el autor escribe su plantilla `.fypp` con `#:for k` (y `#:for d`
       cuando aplique) y sus funciones como Fortran normal: errores y cobertura apuntan a sus líneas
       (D-009), puede hacer `use` y escribir código dependiente del kind o la dimensión. Macros
       chicas, comunes a todas las familias, generan sólo lo repetitivo: el `type` de parámetros, la
       cabecera de cada función (`pure`, `@:DEVICE()`, declaraciones), las derivadas por diferencias
       finitas que el autor no dé, el adaptador OO (macro aparte, retirada en la Fase 7) y el registro
       en el módulo de familia. Motivo: con el cuerpo como texto dentro de una macro grande no se
       puede depender de `k`/`d`, no se puede hacer `use` y todas las líneas colapsan a la del
       `#:call`. La ley bilinear se reescribe con el patrón invertido.
   (b) **Composición desacoplada:** las funciones de una familia que hoy contiene otra ley (p.ej.
       las viscoplásticas, que contienen una de endurecimiento) reciben los valores ya evaluados
       (σ_y y sus derivadas), no la ley; quien compone (material declarado, Fase 7) llama primero a
       `hard_*` y luego a `vp_*`. Sin combinatoria, apto para GPU; los adaptadores OO componen en host
       como hoy.
7. (Golden viscoplásticas, decisión del usuario 2026-10-31) Los bugs encontrados en las leyes
   viscoplásticas **sólo se documentan** (FORD del modelo y esta lista) y se migran con los mismos
   bits en dp; no se corrigen en la Fase 6 (los de NNL y RK, **corregidos por D-061**): RK `dstress_dep` omite ∂σ/∂ep; RK y JCfull dan
   `flow_stress = 0` con epd ≤ 0; MRK y RK dan Inf en epd = epdmax y NaN por encima; MRK salta en
   epd = 0⁺ y su `dstress_dep` es 0 con epd ≤ 1e-12 y finita donde σ es NaN/Inf; con
   F = 1 − χ1·L ≤ 0 la flujo de MRK es plana (σ_u) pero sus derivadas usan F = 1e-10 y, con χ2 > 1,
   son grandes; NNL `dstress_dep`
   ignora los recortes de `flow_stress` (suelos de ep distintos, X ≤ 0.999, `eps_log`); VA deriva en
   el suelo donde σ es plana; Perzyna divide por cero si Y(ep) = 0; literales sin kind en MRK/RK.
   Además (bug de gfortran 15, no de MUSCLE): reasignar un `class(...), allocatable` ya asignado con
   otro tipo dinámico (p.ej. `law%hard_law = otra_ley`) no realoca y desborda el heap; hay que
   desasignar antes. (Nota: los literales de RK escritos con kind dan los mismos bits; ese punto
   desaparece al migrar.)
8. (Piloto viscoplástico JC/RK/Perzyna, decisiones del usuario 2026-10-31) Dos familias en
   `muscle_meta`: `vp` (tensión de flujo σ(ep, epd); módulo `muscle_vp_laws`) y `os` (overstress,
   g(σ_eq, ep); módulo `muscle_vp_overstress_laws`; Perzyna y Chaboche). API de kernel de `vp`:
   parciales `vp_dflow_dep` (∂σ/∂ep) y `vp_dflow_depd` (∂σ/∂epd) **y** la total histórica
   `vp_dstress_dep(…, dt)`, generada por defecto como parcial_ep + parcial_epd/dt (RK escribe la
   suya: su `dt` va dentro de cada término y sacarlo cambiaría bits; D-061 la reescribe con las derivadas recortadas). Las leyes compuestas reciben
   `sy`/`dsy_dep` (D-017.6b); `MODEL_FD` no admite diferencias en ep con σ_y congelado. RK: las
   parciales son coherentes con su bug documentado (`vp_dflow_dep_rk = 0`; corregido por D-061). JCfull: ∂σ/∂ep analítica
   nueva en la API de kernel (con test contra diferencias finitas) y su adaptador OO sigue heredando
   el numérico de la base (golden sin cambios). Las familias `vp`/`os` mantienen el paso FD actual
   (mismos bits que el numérico de las bases).
9. (Golden yield, decisión del usuario 2026-10-31) **Se corrige** el NaN (0/0) de las derivadas
   analíticas de los criterios con tensión equivalente nula (tensor cero e hidrostáticos: von Mises,
   Hill48, CPB06, CPB06ex2, Yld2004): en f = 0 el gradiente y la hessiana devuelven 0 (0 pertenece
   al subdiferencial de un criterio convexo y homogéneo en ese punto; Drucker-Prager ya tenía
   guardas y no cambia). **Cambio de comportamiento aprobado en dp** sólo en esos estados (golden
   de esos registros actualizado). El resto de anomalías del golden de yield **sólo se documenta**
   (como D-017.7): umbral absoluto 1e-10 de `eigenvals` que descarta cortantes chicos sobre una
   hidrostática (CPB06, CPB06ex2, Yld2004); Yld2004 no exactamente insensible a la presión
   (`linear_transform` sobre σ, f ≈ 7e-17·p con AA2090; **corregido el 2026-12-01**, decisión del usuario del
   2026-11-28 en la rama de prueba `perf/tensors-compilers`, punto 22.4(b): L actúa sobre las diferencias
   σ11 − σ33 y σ22 − σ33, como `yield_lin_apply` de CPB06ex2, y Yld2004 y Yld2004p son exactamente insensibles a
   la presión: f(p I + τ X) = f(τ X) bit a bit, el error de f y del gradiente de un desviador chico sobre una
   presión grande ya no crece como ε p/τ; ifx `fast=2` sin IPO quedó 11–18 % más lento en Yld2004p sp, aceptado);
   Drucker-Prager sin `init` (K = 0) da NaN/Inf
   en las derivadas numéricas; en el ápice de Drucker-Prager la derivada analítica (subgradiente) y
   la numérica difieren; la hessiana de CPB06 con k = ±1 y un autovalor nulo es la elegida en
   `curvature`.
10. (Piloto yield von Mises/Hill48/CPB06, 2026-10-31) Diseño de la familia `yield`: argumento
    `sigma` (`2Osym`) y funciones `stress_eq`, `dstress_eq` (→ `2Osym`), `ddstress_eq` (→ `4O3sym`);
    nombres específicos con dimensión `<fam>_<func>_<model>_<d>_<k>` (amplía D-011.4; los modelos sin
    dimensión no la llevan); `MODEL_FD` sobre `2Osym` con `FD_GRAD`/`FD_HESS` (resuelve el límite (c)
    anotado en PLAN); adaptadores OO en 3D (`OO_DIM`); por ahora sólo 3D (los cuerpos usan posiciones
    3D; 2D cuando haya test 2D vs 3D). **Decisiones del usuario:**
    (a) **Evaluación conjunta** en todos los criterios: subrutina
        `yield_stress_eq_and_derivatives(prm, sigma, f, df [, ddf])` con **`ddf` opcional** (si no se
        pide no se calcula: sirve a closest point y a cutting plane sin repetir la descomposición) y
        bandera constante `yield_joint_evaluation(prm)`; por defecto llama a las tres funciones;
        Yld2004 escribe la suya.
    (b) **Parámetros derivados privados:** la maquinaria admite marcar parámetros como privados; los
        derivados (B y L de CPB06, análogos en CPB06ex2, Yld2004 y Drucker-Prager) son privados y el
        inicializador `yield_<m>_init` es la única forma de construir el tipo.
    (c) **CPB06 reescalado por max|λ|** (df homogénea de grado 0, d²f de grado −1): correcto en todo el
        rango en sp (antes Φ subnormal → error o Inf con |σ| ≲ 3e-6) y dp. Implementado con la potencia
        de 2 de max|λ| (escalado exacto): ningún registro analítico dp cambia; sólo 1 registro de la
        derivada numérica de la base (1.8e-12 relativo, 1 ulp de f amplificado por la diferencia).
    (d) **Hessiana de von Mises en forma estable** (9/(4·seq))·(n⊗n), n = dev/seq: sin
        under/overflow (antes seq³ desbordaba en sp con seq ≲ 1.5e-13 o ≳ 7e12). **Cambio de
        comportamiento aprobado en dp**: 17 registros, ≤ 1.7e-16 relativo (redondeo).
11. (Drucker-Prager, CPB06ex2, Yld2004; decisiones del usuario 2026-11-01)
    (a) **Reescalado siempre (D-017.10c) aceptando el redondeo:** con exponentes no enteros o
        grandes (CPB06ex2 a = 5, 12; Yld2004 a = 6) `pow` no es exactamente homogéneo y f cambia en
        ≤ 12 ulp (≤ 2.4e-15 relativo): 77 registros analíticos dp (máx. 1.02e-14 relativo en una hessiana, justo por encima
        del 1e-14 de testing.md: excepción aprobada) y 89 de la derivada numérica de la base (máx.
        9.3e-9). CPB06 (a = 2, 8) no cambia.
    (b) **Umbral sp del eje hidrostático de Drucker-Prager:** 1e-5 relativo (≈ 100·ε_sp; cubre el
        ruido de redondeo q/|σ| ~ 8e-8 y limita la zona donde el gradiente pierde la parte desviadora,
        relevante en estados muy confinados; revisado por el usuario tras la revisión: la regla
        tol^0.442 daba 1e-4); dp sin cambios (1e-9); absoluto sp 1e-30 (equivale a |σ| = 0). Son
        constantes propias del modelo, locales en su módulo.
    (c) El código común de los criterios anisótropos (transformación lineal, pull-backs, términos
        principales y curvatura de la familia CPB) vive en `muscle_anisotropic_yield` (no es un modelo
        registrado).
    (d) **Hessiana de Drucker-Prager en forma estable** (cocientes en vez de q³, q⁴; como D-017.10d):
        antes, en sp, q⁴ desbordaba con q ≳ 4.3e9 y la hessiana salía finita pero incorrecta (10–50%).
        **Cambio de comportamiento aprobado en dp** (redondeo): 94 registros, ≤ 6.7e-16 relativo.
        `stress_eq` y el gradiente conservan r³/q³ (mismos bits): en sp valen para 2e-13 ≲ q ≲ 7e12
        (documentado).
12. (Golden elasticity, decisiones del usuario 2026-11-01)
    (a) **Un solo camino para el desviador:** la plantilla 2D/3D usa la fórmula analítica del
        desviador (la del `stress_dev` 3D actual) en todos los caminos (2D y `_transient`). **Cambio
        de comportamiento aprobado en dp** sólo por redondeo (~1e-16 relativo a la tensión) en los
        registros 2D y `_transient` del desviador; los 3D no transitorios no cambian. Ampliación
        (usuario, 2026-11-01): con ν = 0.5 esos caminos pasan de NaN a su valor finito y correcto (el
        desviador analítico sólo usa μ), igual que el `stress_dev` 3D desde siempre (17 registros);
        la tensión completa sigue siendo NaN (D-017.12b).
    (b) **ν = 0.5 sólo se documenta:** `set_parameters` divide por cero (λ = +Inf; tensión normal NaN
        y tangente con Inf); la elasticidad lineal exige ν < 0.5 (incompresible exacto no soportado).
        También se documentan: las rutas `_transient` y `stress_and_update_3D` ignoran `dstrain`,
        `dtime` e `internal`; no existen `stress_and_update_2D` ni `dstress_dstrain_dev` 2D en la API OO
        (en la API de kernel sí existe el desviador del tangente 2D).
    (c) **Un solo camino también para el desviador del tangente:** la variante `_transient` deja de
        heredar el proyector de la base y usa la fórmula analítica (4/3·μ, −2/3·μ). Cambio aprobado en
        dp en 61 registros: 43 por redondeo (≤ 60 ulp, ≤ 7.6e-15 relativo); 9 con ν = 0.4999 que
        cambian 3.4e-13 relativo (excepción aprobada al 1e-14 de testing.md: el proyector perdía
        precisión por cancelación, error ∝ (λ/μ)·ε; el analítico es el correcto); 9 con ν = 0.5 de NaN
        a finito (como la ampliación de (a)).
    (d) Diseño de la familia `elas` (piloto, 2026-11-01): prefijo `elas`, argumento `strain` (`2Osym`),
        **dimensiones 3D y 2D en la API de kernel** (una plantilla; embebido 2D/3D testeado); funciones
        `stress`, `stress_dev`, `dstress_dstrain`, `dstress_dstrain_dev` (esta última también en 2D,
        nueva en kernel); módulo de familia `muscle_elasticity_laws`; las variantes `_transient` y
        `stress_and_update_3D` quedan fuera de la API de kernel (sólo en el adaptador OO: hoy ignoran
        `dstrain`/`dtime`/`internal`; un modelo con estado irá a la familia viscoelástica). Extensiones
        de `muscle_meta`: bindings OO con dimensión (4-tuplas), `oo_class` (argumentos `class(...)` en
        el adaptador) y parámetros tensoriales de dimensión fija (`'3D4O3sym'`). Parámetros derivados
        privados con `elas_linear_init`.
    (e) (Decisión del usuario tras la revisión, 2026-11-01) **Caché del tangente sólo en el adaptador
        OO:** el tipo de kernel `elas_linear_<k>` guarda sólo λ, μ y e1 y el tangente se ensambla al
        vuelo (mismos bits que el caché); los tangentes cacheados y los flags `calc_tan_3D/2D` quedan
        en el tipo OO histórico. La maquinaria admite componentes sólo-OO en el adaptador.
13. (Golden viscoelasticity, decisiones del usuario 2026-11-01)
    (a) **γ de Maxwell:** γ = (1 − e^{−x})/x, x = dt/τ: el cambio de la serie (3 términos) a la fórmula
        directa pasa de x < 1e-5 a **x < 1e-4 en dp** (umbral óptimo ≈ (24ε)^{1/4}: la fórmula directa
        cancelaba ~3.7e-12 en x = 1e-5, por encima del 1e-12 de testing.md, con un salto en el cambio);
        en sp el umbral se elige por la misma regla. **Cambio aprobado en dp** sólo para
        1e-5 ≤ x < 1e-4; golden de esos registros actualizado.
    (b) **dt ≤ 0 con status y OO unificado:** la API de kernel devuelve un código `status` (constantes
        `STATUS_*`) en vez de abortar: dt < 0 es error en Maxwell y Kelvin; dt = 0 es válido en Maxwell
        (respuesta instantánea) y error en Kelvin. Los adaptadores OO validan igual: dt < 0 también
        aborta en Maxwell en host, como Kelvin. **Cambio de comportamiento aprobado** (Maxwell con
        dt < 0: de Inf/NaN a error).
    (c) **Sólo se documentan:** Maxwell no valida parámetros negativos ni ν = 0.5 (Kelvin sí); Kelvin
        pierde dígitos con dt muy chico (diferencia de términos ∝ ζ/dt); `stress_2D` de
        `Elasticity_frozen` ignora yz/xz de la tensión histórica; las `_transient` ignoran
        dstrain/dtime/internal; `unpack_from_fea` exige `init` previo; los modelos y el estado son
        sólo 3D. Las ramas ya son un array fijo (`MAX_VISCO_BRANCHES = 10`): el pendiente del PLAN
        (`MAXWELL_MAX_BRANCHES`) ya está resuelto.
    (d) Diseño de la familia `visco` (piloto, 2026-11-01): primera familia con estado. Tipos por kind
        de tamaño fijo en `muscle_visco_types`: `visco_state_<k>` (n, strain_e, h(6, MAX)) y
        `visco_coefs_<k>` (dt, k_alg, g_alg, decay, weight); los nombres históricos son alias dp.
        API de kernel (sólo 3D): `visco_step_coefficients(prm, dt, coefs, status)` una vez por
        material y paso (único punto que valida); `visco_freeze(prm, coefs, state_n)` → `elas_frozen_<k>`
        por punto; `visco_update(prm, coefs, state_n, strain_e, state_np1)` con `state_n` intent(in)
        y `state_np1` intent(out) (las ramas inactivas se copian de `state_n`). El genérico se llama
        `visco_step_coefficients` (decisión del usuario) para no chocar con el tipo histórico
        `Visco_coefficients` (Fortran no distingue mayúsculas). La **elasticidad congelada** es el
        modelo `frozen` de la familia `elas` (un solver escrito contra `elas_*` sirve también para
        visco), con **parámetros por punto** (k_alg, g_alg, stress_hist públicos, sin init): en la Fase 7
        el `prm` elástico de un material visco es local del hilo, no un dato mapeado una vez. Parámetros
        de Maxwell/Kelvin privados porque `init` valida (amplía D-017.10b de "derivados" a "validados").
        **Status común** en `src/common/muscle_status.f90`: `STATUS_OK = 0`,
        `STATUS_INVALID_PARAMETER = 101`, `STATUS_INVALID_TIME_STEP = 102`; con error las salidas quedan
        con sus valores por defecto. γ de Maxwell en sp: serie para x < 1e-2. Extensiones de
        `muscle_meta`: `ModelFunc.outs` (subrutinas), tipos `'type:<name>'`, `MODEL_MODULES`, `support`
        y defaults de array/tensor.
14. (Golden kinematics, decisiones del usuario 2026-11-01)
    (a) **Status en la API de kernel; OO igual:** la API de kernel de las cinemáticas finitas valida
        y devuelve `STATUS_*` (nuevo código de deformación inválida en `muscle_status`) cuando
        det F ≤ 0, cuando la inversa de F falla (`ok` de `inverse`) o cuando un autovalor de C queda bajo
        el umbral 1e-12 (antes: resultados numéricos erróneos sin aviso, p.ej. R no ortogonal o ln λ
        perdido con F casi singular). Los adaptadores OO conservan el comportamiento histórico
        (mismos bits).
    (b) **Sólo se documentan:** la pérdida de precisión de la rotación polar R cerca de C ≈ I
        (|RᵀR − I| ≈ 3.3e-11 con F ≈ I + 1e-3, por los proyectores de Cayley-Hamilton con autovalores
        casi repetidos); `stress_spatial`/`stress_material` se ignoran en los tangentes (sin término
        geométrico ni de Jaumann); `to_spatial_tangent` de la logarítmica material es R·C·R/J sin la
        derivada de ln C; `update_incremental` ignora dt y es aditiva; `Corotational%update` sin R
        conserva el R anterior sin usarlo; `update_F_base` deja `strain` desactualizado. Las funciones
        privadas sin uso `finite_get_E_log` y `finite_get_b` se conservan.
    (c) Diseño de la familia `kin` (piloto, 2026-11-01): sin parámetros físicos: tipos de parámetros
        vacíos `kin_<modelo>_<k>` que sólo eligen la cinemática en compilación (mismo contrato `prm`
        que las demás familias; warnings de `prm` sin usar aceptados). Estado `kin_state_<k>` de tamaño
        fijo (F, F_inv, R, J, C, b, b_inv, strain; por defecto la configuración de referencia).
        `kin_update(prm, F, state, status)` es la única función que valida (STATUS_INVALID_DEFORMATION
        = 103: inversa fallida, J ≤ 0 o NaN, autovalor de C ≤ `KIN_EIG_MIN_<k>`: 1e-12 dp, **1e-4 sp**);
        medidas, conversiones PK1/PK2/Cauchy/Kirchhoff (en minúsculas, `kin_pk2_to_cauchy`),
        push-forward/pull-back de tangentes y rotaciones corrotacionales como funciones comunes del
        estado. Módulo de familia `muscle_kin_laws` (la fachada OO `muscle_kinematics` sigue exportando
        sólo lo histórico hasta la Fase 7). Small strain sólo escribe `strain`.
    (d) **Corrotacional:** función propia de la familia `kin_corot_update(prm, strain, state, status
        [, R])` sobre el mismo `kin_state`; sin R → R = I y `has_rotation` falso, como hoy.
    (e) **Logarítmica espacial:** el status se decide sólo con los autovalores de C (los de b son los
        mismos); se reutiliza la descomposición si no cambia bits.
    (f) **Convención común de error (todas las familias):** con status ≠ `STATUS_OK` las salidas no
        deben usarse (pueden quedar calculadas o en sus valores por defecto, según convenga a cada
        familia para conservar bits; visco las deja por defecto y kin calculadas). El solver de la
        Fase 7 comprueba siempre el status. Documentado en `muscle_status`.

## D-018 — Fase 7: alcance y diseño de los materiales declarados
**Estado:** Aceptada (2026-11-01, decisiones del usuario)
**Contexto:** plan de la Fase 7 (D-008). Hay cinco solvers OO, sólo 3D y sólo dp, y ninguno tiene golden
(`closest_point`, `closest_point_perzyna`, `closest_point_time`, `closest_point_2`, `cutting_plane`).
**Decisión:**
1. **Se portan los cinco solvers.**
   - `closest_point_2` lleva LU propio en vez de LAPACK (D-016).
   - `cutting_plane` se porta como algoritmo explícito.
   - Ambos se limpian de `print`/`write` (no hay salida en el kernel).
2. **`closest_point_time` se porta tal cual,** con los mismos bits en dp. Sus bugs se documentan en
   PROBLEMAS.md: `strain_p` sin inicializar en el tangente elástico, chequeo elástico con epd = 0 y
   `strain_p` sin omega.
3. **Tolerancia del Newton relativa en ambos kinds** (|f| < tol·σ_y), con valor por defecto por kind y
   configurable en el material. Valores por defecto: `sp` 1e-5 (≈ 84 ε) y `dp` 1e-10 (hoy 1e-5
   absoluto ≈ 3e-8 relativo con σ_y ≈ 300 MPa). El solver OO `closest_point` recibe el mismo
   criterio, para que OO y kernel den los mismos bits hasta el retiro.
   - Es un cambio aprobado en dp: cambian iteraciones y bits.
   - El golden se captura antes con el código original y después se actualizan sólo los registros
     afectados («Updated (D-018.3, approved)»).
4. **Alcance:** todos los modelos, incluidas las cinemáticas finitas (TL/UL/logarítmicas/corrotacional)
   y la elasticidad visco congelada.
5. **Cuerpo único de solver:**
   - Llama a los genéricos de familia `<fam>_<func>` de la Fase 6, que se resuelven en compilación por
     el tipo de parámetros.
   - Por material sólo cambian los tipos de los componentes.
   - **Enmienda D-008.1:** no hay renombre en `use`.
   - El cuerpo es un `.fypp` incluido por la plantilla de material con `k` fijado (D-009, D-017.6).
6. **Tangente:** analítico en el kernel. Las diferencias finitas quedan para tests/host, como
   verificación y sin closures.
7. **API por lotes en SoA:** `eps(npts,6)`, `sig(npts,6)` y `hsv(npts,NSTATE)`.
   - La tensión va en `sig`, no en el estado.
   - Para el multifase se pasa la lista de índices `idx(:)`.
8. **Retiro del OO:** los `Base_*`, adaptadores OO, la API `procedure(...)`, `*_host` de closures y
   `Plastic_material_history` se retiran al final de la Fase 7, cuando todos los tests de solvers usen
   la API nueva contra el golden.
9. **Registro de materiales:** archivo separado `tools/fypp/muscle_materials.py`.
   - Trae por defecto un registro de prueba que cubre cada modelo.
   - `-DMUSCLE_MATERIALS=<ruta>` lo reemplaza.
   - Lo valida `muscle_meta`.
10. **Anomalías del golden de solvers (2026-11-01):**
    - (a) `closest_point`: con iteraciones agotadas reporta `min(iters, iter_nw)`, como perzyna (cambio
      aprobado en los registros no convergidos).
    - (b) `closest_point_time`: el chequeo elástico pasa a f = q − σ_flujo ≤ tol, sin división. Hoy
      σ_flujo(ep, 0) = 0 da NaN. Es un cambio aprobado que afecta sólo a los registros hoy NaN o no
      convergidos; el resto de `time` queda tal cual (D-018.2).
    - (c) `closest_point_2` sin dγ ≥ 0 (ep negativo con incremento grande): documentado, port fiel.
    - (d) `closest_point_time` + RK: el tangente analítico difiere ~8 % del numérico (NNL 3.5e-4):
      documentado, sin investigar.
    - Las salidas en pasos no convergidos (tensión 0 en `time`/`cp2`) quedan cubiertas por D-017.14f.
11. **Piloto `closest_point` (2026-11-02):**
    - (a) El residuo de deformación plástica del Newton usa la misma tolerancia por kind (adimensional),
      en vez de 1e-5 absoluto. Es un cambio aprobado en dp, incluido en los registros
      «Updated (D-018.3/D-018.10a)».
    - (b) El denominador de |f|/σ_y es `max(σ_y, SY_MIN)`, para que un ablandamiento hasta cero no
      bloquee la convergencia.
    - (c) `TOL_ELASTIC` por kind en `muscle_kinds`: `dp` 1e-8 (histórico) y `sp` 1e-5. Se mantiene
      «iters = 0 ⇔ elástico».
    - (d) El hsv del material no lleva la tensión: `MAT_<NAME>_NSTATE = 7` (strain_p 6 + ep 1), con
      pack/unpack propio del material (D-018.7). Con elasticidad visco congelada son
      7 + 6 + 6·`visco_branches` (D-018.14).
    - (e) Los tests históricos OO (hill48, cpb06, cpb06ex2, yld2004) pasan a `iters ≤ 7` por D-018.3.
    - (f) Nuevo status `STATUS_NOT_CONVERGED = 104`. Hay un genérico `mat_update` común a todos los
      módulos de material (los específicos difieren en el tipo). `golden_finish(partial)` sirve para
      tests que comparan un subconjunto de un golden.
    - (g) Materiales sólo 3D: la familia yield es sólo 3D. El 2D queda fuera de la Fase 7.
12. **`perzyna` y `time` (2026-11-02):**
    - (a) Los residuos de Perzyna se escalan a tensión: C:R_εp y R_λ/(Δt·∂g/∂σ_eq) (error de
      sobretensión, independiente de η) se comparan con tol·max(σ_y, SY_MIN). R_λ·n:C:n se descartó:
      con η chico el redondeo de σ/σ_y − 1 se amplifica por dt/η·n:C:n y no converge.
      C:R_εp tiene un piso de redondeo: max(tol·max(σ_y, SY_MIN), 8·ε_k·max|C_ij|·|εp|)
      (`RES_FLOOR_ROUNDINGS`). Así sp converge con incrementos grandes (ep ≈ 20× la deformación de
      fluencia). En dp no cambia ningún registro. Así se corrige la precisión de sp
      (con residuos en deformación y tol 1e-5 el error llegaba a 5e-3). Cambio aprobado en dp, aplicado
      también al OO.
    - (b) `jcfull`: el OO usa el `dstress_dep` analítico del kernel en lugar del de diferencias finitas
      (D-017.8), con los mismos bits OO/kernel. Se actualizan los registros jcfull del golden de
      `time` y sus `dstress_dep` en `vp_laws_dp.txt` (18 registros). En sp no se comprueba jcfull: el
      paso 1 no converge y después difiere ~6e-4, porque el flujo es 0 a tasa nula (D-017.7).
    - (c) Firma uniforme: todos los `mat_update` reciben `dt` después de `strain`, y `closest_point`
      lo ignora.
    - (d) El chequeo elástico de `time` (D-018.10b) usa `TOL_ELASTIC·max(σ_flujo, SY_MIN)`.
      `SY_MIN_<k>` se define por kind en `muscle_kinds`.
    - (e) El pack/unpack de hsv es común (`muscle_plastic_state_hsv.fypp`, hoy `src/materials/muscle_material_kernel.fypp`). `MaterialSolver` declara
      las familias compuestas (`composes`) y si el solver usa `dt`.
    - (f) Los goldens comparan NaN = NaN sin mirar signo ni payload. El signo del NaN depende del
      orden de operandos que elige el compilador.
13. **`closest_point_2` y `cutting_plane` (2026-11-02):**
    - (a) `cp2`, en OO y en kernel, resuelve el 7x7 con `LU7SOLVE` en lugar de LAPACK `dgesv` (D-018.1,
      D-016.10). Con LU singular deja el iterado sin cambiar y devuelve `STATUS_NOT_CONVERGED`.
    - (b) `cp2` usa la tolerancia relativa por kind, tanto en f como en el residuo de deformación
      plástica (como D-018.11a). Su chequeo elástico pasa del histórico −1e-16 a
      `TOL_ELASTIC_k·max(σ_y, SY_MIN_k)`, igual que `closest_point`. Cambio aprobado en dp.
    - (c) El tangente de `cp2` es el tangente consistente de `closest_point` (complemento de Schur
      compartido en `muscle_closest_point_tangent.fypp`). La guarda es `|dγ| ≤ 1e-12`, para que el
      estado con dγ < 0 (D-018.10c) reciba el tangente consistente. En `closest_point` no cambia nada,
      porque allí dγ ≥ 0.
    - (d) `cutting_plane` devuelve el tangente continuo elastoplástico C − (C:n⊗n:C)/(n:C:n + h')
      (el original no tenía tangente), verificado contra diferencias finitas con la tolerancia que
      corresponde a la diferencia entre continuo y algorítmico. Esa diferencia llega a 0.38 de la
      componente mayor, así que el chequeo por diferencias finitas (tol 1.2) sólo detecta errores
      groseros. Sólo el kernel tiene tangente: el `cutting_plane` OO no tiene salida de tangente.
    - (e) `MaterialSolver.iter_nw` es el límite de iteraciones por solver: 200 por defecto, 100 en
      `cutting_plane` (valor histórico).
14. **Materiales con elasticidad visco congelada (2026-11-02):**
    - (a) El registro tiene `elas='frozen'`, `visco='maxwell'|'kelvin'` y `visco_branches` (máximo de
      ramas por material, ≤ `MAX_VISCO_BRANCHES`, que ahora vive en `muscle_meta.py`).
    - (b) El hsv es 7 + 6 (strain_e) + 6·`visco_branches`. El estado es `visco_plastic_state_<k>`
      (composición de `plastic` + `visco`). Al hacer unpack, `n_branches = visco_branches`; los
      kernels usan `prm%n`.
    - (c) Los cuerpos de solver reciben `elas` como argumento (`SOLVE(mat, elas, ...)`), sin copiar
      el material por punto.
    - (d) `visco_step_coefficients` se calcula **una vez por lote/paso** (D-017.13d), no por punto,
      y el kernel de punto recibe los coeficientes. Ahí se comprueban también el número de ramas
      (`STATUS_INVALID_PARAMETER`) y dt.
    - (e) Orden por punto: `visco_freeze` → `SOLVE` → `visco_update(strain − strain_p)`, igual que
      el golden. `visco_update` se llama también si no converge (D-017.14f).
    - (f) Queda pendiente para la Fase 8, después de perfilar: el kernel sigue usando
      `visco_state` con `h(6, MAX_VISCO_BRANCHES)`; `visco_branches` sólo reduce el hsv.
15. **Materiales con cinemáticas finitas (2026-11-02):**
    - (a) El kernel recibe F_n y F_{n+1} (DFGRD0/1). La firma de pequeñas deformaciones no cambia.
      El cuerpo del solver trabaja igual sobre `ks%strain` (E, e, ½ln C o ½ln b), y `strain_p`/ep se
      guardan en esa medida.
    - (b) El término geométrico/de tasa se agrega ahora: función de familia
      `kin_geometric_tangent` y campo del material `tangent_rate = 'none'|'jaumann'`, verificado
      contra diferencias finitas de σ(F).
    - (c) Se corrige el tangente espacial logarítmico material para incluir la derivada de ln C.
      Cambio aprobado: se actualizan los registros de kin afectados y el adaptador OO da los mismos
      bits.
    - (d) Corrotacional: R_n se guarda en el hsv (+9 reales sólo en esos materiales).
    - (e) Referencias: no hay composición histórica de solver con cinemática, así que se usan
      oráculos físicos y un golden dp del kernel nuevo como regresión:
      - con F → I coincide con pequeñas deformaciones;
      - es invariante ante rotación rígida;
      - tracción uniaxial log + von Mises contra la solución analítica;
      - tangente contra diferencias finitas.
    - (f) **Enmiendas tras el análisis con diferencias finitas (2026-11-02):**
      - Se corrigen los tangentes espaciales de **todas** las cinemáticas, como cambio aprobado igual
        que (c):
        - UL: le faltaban ∂e/∂ε y σ⊗I (34 % de error);
        - log espacial: le faltaba d ln b/db;
        - log material: le faltaban la derivada de ln C y el giro de R.
      - `kin_geometric_tangent` = (1/J)∂τ/∂ε a tensión constitutiva fija:
        - TL: el término de σ;
        - UL: σ⊗I;
        - log espacial y pequeñas deformaciones: 0;
        - log material: el término de dR.
      - `tangent_rate='jaumann'` = `to_spatial_tangent` + `kin_geometric_tangent` = (1/J)∂(Jσ)/∂ε con
        δF = sym(δε)·F (tasa de Jaumann de Kirchhoff, Abaqus/ANSYS). `'none'` = `to_spatial_tangent`.
      - ~~Corrotacional: medida total ln U de la polar de F_{n+1}.~~ Reemplazado por la «Corrotacional
        rotada por el FE» (más abajo). **Se descarta (d):** no se guarda R_n.
      - Medidas espaciales (UL, log espacial): `strain_p` se rota con ΔR = R_{n+1}·R_nᵀ en cada paso
        (formulación objetiva). R_n sale de la polar de F_n, que llega como argumento, así que no hay
        hsv extra. El oráculo de rotación rígida se aplica a todas las medidas.
      - Criterios anisótropos con medidas espaciales (UL, log espacial): la anisotropía se evalúa en
        el marco rotado, f(Rᵀσ R), con R de la polar de F_{n+1}, y el gradiente y la hessiana se
        llevan de vuelta con R. Así la formulación es objetiva con cualquier criterio. Los criterios
        isótropos (von Mises, Drucker-Prager) no rotan, para conservar los bits. Exige elasticidad
        isótropa, y el validador lo comprueba. En el registro de
        `kin_geometric_tangent` de UL, σ⊗I va en el término geométrico; `to_spatial_tangent` sólo
        lleva ∂e/∂ε.
      - **Cinemáticas en sp (2026-11-02):** la polar y el logaritmo espectrales fallan en sp con
        deformaciones chicas: R no es ortogonal (|RᵀR − I| = 7e-4 con 4e-4 de deformación) y ln C pierde
        la parte desviadora cuando las brechas entre autovalores son ≲ 1e-2. Se usan algoritmos
        robustos **sólo en sp**, y dp conserva sus bits:
        - R por iteración de Newton/Higham con un número fijo de iteraciones;
        - ln C / ln b y sus derivadas con una descomposición espectral de Jacobi (6 barridos fijos);
          la serie (`log_ratio`) sólo se usa en el tangente cuando los autovalores están cerca.
      - **Corrotacional rotada por el FE (2026-11-02, reemplaza «medida total ln U»):** como en
        Abaqus y ANSYS, el FE entrega la tensión y la deformación ya rotadas al marco corrotacional.
        - El material corrotacional es el kernel de pequeñas deformaciones alimentado con la
          deformación rotada, más el tangente de Jaumann.
        - `strain_p` del hsv la rota el adaptador UMAT con `DROT` (paso 8): Abaqus no rota `STATEV`.
          Falta confirmar cómo trata ANSYS sus `ustatev`.
        - Se elimina el ln U total calculado con la polar de F en el kernel.
      - Cobertura de solvers con cinemáticas: `closest_point`, `perzyna`, `time` y `cp2`. El validador
        rechaza las cinemáticas con `cutting_plane`, porque su tangente continuo no es consistente
        (D-018.13d), y también con elasticidad visco.
16. **API por lotes (2026-11-02):**
    - (a) La API es `muscle_update_<name>(mat, eps | F_n, F_np1, dt, hsv_n, hsv_np1, sig, status, iters
      [, ddsdde][, idx])`, en SoA, con arrays `contiguous` y `npts = size(sig,1)`.
      - F va por filas en el orden `ten_3D2O%vals`, column-major, igual que `reshape(DFGRD,[9])`.
      - `ddsdde(p,i,j) = ∂σ_i/∂γ_j`, con corte ingenieril en j = 4..6, igual que DDSDDE de UMAT.
      - Corrotacional recibe `eps`.
      - Con `idx`, el resto de las filas no se toca, y `idx` no puede tener índices repetidos.
    - (b) Los opcionales (`ddsdde`, `idx`) se resuelven en el host, con 4 bucles privados por kind
      generados desde una sola fuente. `iters` es obligatorio. Ningún opcional entra en la región de
      dispositivo (decisión del usuario).
    - (c) Macro `BATCH_LOOP`:
      - en CPU expande a `!$omp parallel do`;
      - con `MUSCLE_GPU` expande a `!$omp target teams distribute parallel do map(present, alloc: mat,
        arrays...)`, más `map(to: coefs)` en los materiales visco.
      - `mat` también tiene que estar presente: quien llama la mapea una vez (decisión del usuario,
        coherente con D-008.2).
      - gfortran 15 rechaza `map(present: x)`; la forma OpenMP 5.1 `present, alloc` funciona.
    - (d) Visco: si `mat_step` falla, cada punto a calcular recibe ese status con iters = 0 y no se
      escribe nada más. Se hace dentro del bucle porque status/iters viven en el dispositivo.
    - (e) No hay chequeos de tamaño en tiempo de ejecución: el contrato de extensiones, rango de `idx`
      y contigüidad queda documentado en la API.
    - (f) Pendiente para la Fase 8:
      - camino `is_device_ptr` para memoria de dispositivo pura (`omp_target_alloc`, cuFFT), que no
        está en la tabla `present`;
      - verificar el modificador `present` en nvhpc. OpenMP 6.0 depreca `alloc` en favor de `storage`.
17. **API genérica para integración con programas FE (2026-11-02; reemplaza D-008.3 «adaptadores
    UMAT generados por material»):** la librería no trae adaptadores. Cada usuario escribe el suyo
    para cualquier programa FE, con estas piezas generadas por material:
    - (a) `mat_init_<name>(mat, props(:), status)`: el orden de parámetros se genera por material,
      con `MAT_<NAME>_NPROPS` y una tabla del orden en la documentación. Llama a los `*_init`.
    - (b) Una API de punto con arrays planos, `muscle_point_<name>(mat, strain(6) | F_n(9), F_np1(9),
      dt, hsv_n, hsv_np1, stress(6), status, iters[, ddsdde(6,6)])`, sin tipos derivados de tensores.
      Usa las mismas convenciones que el lote (D-018.16a).
    - (c) Un helper para rotar las partes tensoriales del hsv con una rotación incremental (DROT u
      otra), para los FE que no rotan sus variables de estado (D-018.15f, corrotacional).
    - (d) Ejemplos en `pages/integration.md`: esqueletos de UMAT (Abaqus), USERMAT (ANSYS) y umat41
      (LS-DYNA), sin compilar ni probar contra el FE. La duda de los `ustatev` de ANSYS queda
      anotada en el ejemplo.
    - (e) Parámetros (decisión del usuario, 2026-11-02):
      - `muscle_meta` es la **fuente única**: los `PARAMS` de cada modelo y, cuando difieren, las
        entradas de su init. Las plantillas los leen de ahí, con los mismos bits.
      - Orden de props:
        - Maxwell: bulk, shear_inf y luego `visco_branches` pares (shear, tau);
        - `hardening_mode` va como real redondeado con `nint`;
        - `T_current` de jcfull cuenta como prop;
        - `tol` e `iter_nw` van al final.
    - (f) `mat_rotate_hsv_<name>` sólo se genera para materiales con entrada de deformación (pequeñas
      deformaciones y corrotacional). Los que reciben F ya son objetivos (ΔR).
    - (g) La API de punto de los materiales visco recibe `coefs` de `mat_step`, igual que `mat_update`.
      Las notas de LS-DYNA en los ejemplos (`IHYPER`, `IBULK`/`IG`, sin rotación en `umat41`) están
      sin verificar.
    - (h) `mat_init_<name>` (2026-11-02):
      - Con menos props que `MAT_<NAME>_NPROPS` devuelve `STATUS_INVALID_PARAMETER`; los sobrantes se
        ignoran.
      - `tol` ≤ 0 o `iter_nw` ≤ 0 también son error, sin valor por defecto (decisión del usuario).
      - Valida además lo que puede comprobar barato: el `hardening_mode` de DP fuera de 1..3, ν fuera
        de (−1, 0.5) y E ≤ 0. Los init de los modelos y el OO no cambian.
      - Para los materiales visco congelados, los componentes van en el orden del tipo del material:
        el modelo visco ocupa el lugar de elas.
18. **Retiro del OO (paso 9, 2026-11-02; detalla D-018.8):**
    - (a) Los casos del golden de solvers sin material en el registro (cp 12/22, perzyna 7/16) se
      cubren añadiendo unos 15 materiales al registro de prueba. No se borra ningún registro de
      solver.
    - (b) Se borra la API de math con `procedure(...)` (`derivative*`, módulos `*_host`) y quedan las
      macros de `include/muscle_fd.fypp`. Se quitan las exenciones host-only del lint que ya no
      hagan falta. Los goldens de derivadas se generan con las macros, y si el compilador integra la
      función y cambian bits se documenta una tolerancia (D-016.9).
    - (c) No hay capa host de conveniencia. Se publica en `pages/` una tabla de equivalencias de API
      vieja a nueva, con lo que se pierde:
      - commit/rollback transaccional (el FE guarda `hsv_n`);
      - elegir el modelo en tiempo de ejecución (queda la unión etiquetada opcional);
      - modelos propios por extensión de clase;
      - `set_parameters`/`to_string`.
    - (d) Se borra la fachada `muscle_kinematics`.
    - (e) Se mantienen `muscle_tensors`, `muscle_tensor_functions`, los `*_tbp` de tensores y
      `muscle_tensor_io` (UDTIO).
    - (f) Goldens: se conservan los `.txt`, y cada generador pasa a la API kernel con las mismas
      claves. Sólo se borran los registros sin equivalente en kernel, con una línea
      «Removed (D-018.8)»:
      - elas: `to_string`, flags de caché y defaults de `Base`;
      - yield: `base numeric`;
      - vp: defaults de diferencias finitas de las bases;
      - visco: commit/rollback.
      `plastic_history_dp.txt` se retira entero, porque `pack/unpack` ya se compara en
      `plastic_state_kinds`. En cada commit de migración `regenerate.sh` tiene que dejar los `.txt`
      sin diferencias, salvo las bajas declaradas.
    - (g) Las pruebas físicas que sólo existen en OO se portan al kernel antes de borrar:
      - valores r y cortante de los criterios anisótropos;
      - incremento grande;
      - relajación exacta y η→0 en Perzyna;
      - radial cerrado;
      - relajación analítica y `time_step_limits` en visco;
      - roundtrips de cinemáticas;
      - Chaboche.
      La prueba `joint` (extensión de clase) se borra.
    - (h) Golden de `time`: el tangente numérico del OO volvía a resolver arrancando en caliente desde la
      iteración convergida (dλ, ω), y el kernel no lo hace. Los registros `tangent_num` pasan a
      diferencias finitas desde t_n; cambian 80 de 136, ≤ 1.5e-7 relativo salvo el caso 14, que no
      converge. Cambio aprobado: «Updated (D-018.18h, approved)».
    - (i) Antes de borrar los solvers OO se portan a materiales los tests de acople que los usaban:
      visco Maxwell/Kelvin + closest_point y el tangente mixto de Chaboche.
    - (j) Golden de yield: se borran los 15 registros `constructor` de cpb06 (6), cpb06ex2 (5) y
      yld2004 (4), porque leen parámetros derivados que en el kernel son privados (D-017.10b). Ya pasaba
      lo mismo con Drucker-Prager, y los registros analíticos siguen detectando un init erróneo.
    - (k) Golden de elas: además de lo listado en (f), se borran los 413 registros de las sobrecargas
      transient y de `stress_and_update`, porque el kernel no tiene API equivalente y los registros
      no transient que quedan ya cubren esos valores. En total se quitan 962 de 1311.
    - (l) Golden de cinemáticas: se borran los ~247 registros de comportamiento sólo OO:
      - push/pull identidad de pequeñas deformaciones;
      - corrotacional «sin R» y copia polimórfica;
      - `update_F_base`;
      - defaults.
      Además se quita `has_rotation` de los 20 registros de estado corrotacional. El resto sale del
      kernel, bit a bit.
    - (m) Math (E4): se borran los 20 registros de diferencias hacia adelante de matrices 3x3
      (`derivative_escalar_tensor3x3`, `_3x3sym2`) de `math_operations_dp.txt`, porque no hay macro
      equivalente y ningún kernel las usa. También se borra `FD_STEP_FWD_<k>`, que queda sin usos.
      Los goldens de derivadas se reproducen bit a bit con las macros (`-fno-inline`, D-016.9).
19. **Bugs del smoke test (2026-11-03):**
    - (a) **dp, logarítmicas cerca de F = I.** (**Reemplazada por D-032**, 2026-11-12: `eigenprojections` usa
      `spectral_decomposition`, precisa (pocos ε) en todas las brechas, y la franja `JACOBI_GAP_LO/HI` se retiró.) La forma
      cerrada (autovalores + proyectores de
      Cayley-Hamilton) toma las raíces como repetidas cuando |D_a| ≤ 1e-11·λmax². Con brechas
      < ~3e-6 queda P = I/3 y ln C pierde la parte desviadora (σ = 0 en corte puro).
      - Corrección **híbrida** (decisión del usuario): en dp se usa Jacobi sólo cuando la brecha
        relativa mínima entre autovalores cae en una franja intermedia; fuera de ella sigue la forma
        cerrada. La franja propuesta es [~1e-12, ~1e-3); se mide y se fija como constante en
        `muscle_kinds`.
      - Las brechas de redondeo (~1e-16, casos rotados casi repetidos) quedan en la forma cerrada,
        donde I/3 es exacto.
      - sp sigue siempre con Jacobi.
      - Los registros afectados se actualizan como cambio aprobado.
    - (b) **Newton de `time` en el piso de tasa de JC.** `vp_jc_rate` da derivada 0 en el piso, el
      primer paso se pasa y el recorte con ω deja una convergencia lineal (124–200 iteraciones). En
      el piso se usa la **derivada por la derecha**. Cambian sólo los registros de `time` cuya
      historia tocaba el recorte, más sus tangentes.
    - (c) **JC con flujo negativo en el piso:** `mat_init_<name>` devuelve `STATUS_INVALID_PARAMETER`
      si C·|ln(epmin/epdmax)| ≥ 1 (regla de dominio en `muscle_meta`). Los init de modelo no cambian.
    - (d) Aplicación (2026-11-03):
      - Franja de Jacobi en dp: `KIN_JACOBI_GAP_LO/HI_dp` = [1e-12, 1e-2), medida contra una
        referencia en cuádruple precisión.
        - Con la forma cerrada, el error de ln C es ≈ eps/gap², y por debajo de ~1.8e-6 pierde todo
          el desviador.
        - Jacobi da error ≈ eps/gap y RᵀR − I ≤ 1.4e-15.
        - Saltos en los bordes: σ ≤ 1.1e-11 y tangente ≤ 2.6e-11 relativos.
        - sp: [0, huge), es decir, siempre Jacobi.
      - JC: la ley pública conserva su derivada verdadera, 0 en la región plana. El solver `time`
        usa la derivada por la derecha sólo para la dirección de Newton (decisión del usuario).
        - Iteraciones: jc1 124–129 → 7–8, jc3 130–178 → 7.
        - jc2 sube de 4–9 a 6–11 iteraciones; aceptado.

## D-019 — Fase 8: build GPU
**Estado:** Aceptada (2026-11-03, decisiones del usuario)
**Contexto:** el único hardware disponible es una Intel UHD 770 (ifx/spir64): sp nativo, dp emulado,
que falla con kernels grandes. No hay GPU NVIDIA ni AMD. Los backends de offload de gfortran 15
(`gcc-15-offload-nvptx`/`amdgcn`) ya están instalados.
**Decisión:**
1. **Verificación:**
   - En la Intel se ejecutan los tests target vs CPU en sp, y en dp sólo en los kernels chicos que
     la emulación soporta.
   - Para nvptx y amdgcn se exige compilar y enlazar.
   - La ejecución en NVIDIA/AMD la hace el usuario en otra máquina.
2. El prototipo FFT → MUSCLE → iFFT pasa a la Fase 9.
3. `tools/check.sh` compila **siempre** los tres targets (nvptx y amdgcn con enlace; ifx spir64 con
   build y ctest de los tests target en la GPU, con `systemd-run` y límites de memoria y tiempo).
4. **Paso 1 (2026-11-03):**
   - (a) Flags (`cmake/MuscleGpu.cmake`, PUBLIC en `muscle`):
     - NVPTX: `-fopenmp -foffload=nvptx-none`.
     - AMDGCN: `-foffload=amdgcn-amdhsa -foffload-options=amdgcn-amdhsa=-march=gfx90a`, con
       `MUSCLE_GPU_ARCH` en caché.
     - gfortran enlaza también `-lgomp` con `--no-as-needed`.
     - SPIR64: `-fiopenmp -fopenmp-targets=spir64`.
   - (b) `check.sh` en los builds GPU construye sólo la librería y los tests target, con NVPTX y AMDGCN
     en paralelo (decisión del usuario). El enlace completo de todos los tests queda en
     `check.sh --gpu-full`.
   - (c) El `matmul` vector×matriz de `2Osym : 4O2sym` se escribe como sumas explícitas **siempre**,
     porque ifx genera código de dispositivo roto. Es un cambio aprobado en dp: ≤ 2.2e-16 relativo a la
     componente mayor de cada resultado (no ≤ 1 ulp por componente: en una componente chica de 2D llega
     a 144 ulp de esa componente). Cambian 6 registros del golden de contracciones.
   - (d) fypp corre con `--line-numbering-mode=nocontlines`, porque ifx rechaza un `#line` entre las
     mitades de un literal partido. Enmienda D-009; el código CPU no cambia.
   - (e) Pendientes del paso 2:
     - ifx con fallback en host da NaN en las regiones target de `kin_kinds`;
     - los `mat_batch*` necesitan datos ya mapeados (`map(present)`);
     - `math_kernels_target` no carga con dp emulado (`__isinfd`/`__isnand` sin resolver).
   - (f) ifx 2026.2 da un error interno al compilar 5 tests `tensors-types-*_kinds`: `call p%init`
     sobre un tipo exportado con dos nombres por `muscle_tensors`. Documentado en PROBLEMAS.md.
5. **Paso 2 (2026-11-03):**
   - (a) Tolerancia en dispositivo `TOL_DEVICE_<k>` = 64 ε por punto, multiplicada por la amplificación
     del punto cuando el kernel la tiene:
     - κ∞ en LU;
     - κ(C) en cinemáticas;
     - 1/h en diferencias finitas.
     En host fallback se exigen los mismos bits. Errores medidos en la Intel:
     - eigen 1.7/2.0 ε;
     - LU 0.1 ε·κ∞;
     - cinemáticas ≤ 7.4/19 ε·κ(C).
   - (b) `exponent()` se reemplaza por `fp_exponent`, leído de los bits IEEE. Da los mismos bits en CPU.
     ifx implementa `exponent` con `for_exponent8_v`, que no existe con dp emulado. Un lint lo prohíbe.
   - (c) `mat_batch*` se excluyen en la GPU Intel y se documentan (decisión del usuario): IGC compila mal
     closest_point/closest_point_2 con más de un work item. NVIDIA/AMD los corre el usuario.
   - (d) `mat_kernels_target` se divide en un test por material, porque la imagen de 12 materiales
     supera los 4 GB / 300 s del JIT.
   - (e) Se agregan tests target directos, generados por fypp, para las funciones libres de tensores y
     los genéricos de familia (decisión del usuario).
   - (f) Aplicación de (d) y (e):
     - `tests/gpu/target_cases.py` define los casos y genera una imagen chica por test, con label
       `target` en ctest y target `build_target_tests`.
     - Tests target generados: 20 de tensores (5 familias × 2 dims × 2 kinds), 12 de genéricos de
       familia y 24 de materiales (12 materiales × kind). En CPU son 172 tests, y en host fallback los
       target dan los mismos bits.
     - En la GPU Intel corren 38 tests, dentro de 64 ε. Se excluyen por IGC:
       - los materiales closest_point, cp2 y time en sp (device lost u otros iterados);
       - todos los materiales en dp (fallos no reproducibles con dp emulado).
       (Nota 2026-11-12: el device lost de la mayoría de los sp era el temporal de `COND_INF` (D-030); con D-030 y
       D-031 vuelven a pasar 8 de ellos, `tools/gpu_skip_tests.sh`.)
       NVIDIA/AMD sólo compilan y enlazan.
6. **Pasos 3–4 (2026-11-03):**
   - (a) `eigenvals` con raíz repetida: si `n2 <= n1/huge` va al límite sin dividir. Mismos bits; hay
     test con trampas de división por cero, overflow e invalid.
   - (b) `tools/audit_kernels.sh` busca símbolos de runtime host en las imágenes de dispositivo:
     PTX/GCN con `-save-temps`, y `llvm-nm` en spir64. `check.sh` lo corre siempre, incluido un build
     Release dp nvptx (estricto). Reemplazos sin cambio de bits:
     - `reshape` por `VEC9_TO_MAT33`/`MAT33_TO_VEC9`;
     - el frente de `lu_solve` y los resultados anidados de `kin_*_tangent` por locales (sin
       `malloc`/`free`);
     - `leadz` por un bucle (lint `fortran-rt`).
   - (c) Permitidos:
     - en Debug, `_gfortran_runtime_error_at` (`-fcheck`) y `_gfortran_matmul_*` (sin inlining en
       -O0);
     - en SPIR64, `for_scale4_v/8_v` (`scale()`): su reemplazo provoca device lost en IGC.
       **Reemplazado por D-030/D-031** (2026-11-12): el device lost venía del temporal de `COND_INF`; `scale()` se
       reemplazó por `fp_scale` y la auditoría ya no lo permite.
7. **Paso 5 (2026-11-03, decisiones del usuario):**
   - (a) Hay una variante `muscle_update_<name>_dev` para memoria de dispositivo pura
     (`omp_target_alloc`, cuFFT). Usa el mismo cuerpo de lote con `has_device_addr`/`is_device_ptr` en
     lugar de `map(present)`, y la API actual no cambia.
   - (b) Cada material tiene su propio tipo de estado visco, con NB = `visco_branches`, en lugar de
     `h(6, MAX_VISCO_BRANCHES)`. Mismos bits.
   - (c) También entran:
     - TL/UL sin la polar, cuando el kernel no usa R (mismos bits en las salidas usadas, o se reporta);
     - medir registros/spills donde la cadena lo permita (amdgcn: metadatos `.vgpr_count`; spir64:
       dumps de IGC). En nvptx sin `ptxas` de CUDA no se puede.
     - `present`/`storage` (OpenMP 6): sólo se documenta mientras los compiladores no acepten
       `storage`.
   - (d) Etapa A aplicada:
     - `muscle_update_<name>_dev` usa `has_device_addr` en los arrays y `map(present, alloc:)` sólo
       en `mat`, sin `is_device_ptr` (ifx lo depreca en arrays que no son `c_ptr`). En CPU llama a los
       bucles normales.
     - El nombre más largo de material baja de 48 a 45 caracteres.
     - En la Intel corren sólo los casos `_dev` de cutting plane en sp. Perzyna sp y todo dp quedan
       excluidos (IGC, dp emulado).
   - (e) Etapa B aplicada. Cada material visco tiene:
     - `mat_state_<name>_<k>` (`plastic` + `visco`);
     - `mat_vstate_<name>_<k>` (`strain_e`, `h(6, visco_branches)`).
     La familia visco agrega `visco_freeze_branches`/`visco_update_branches` (`h(6, nb)` de forma
     explícita), y los `freeze`/`update` de Maxwell y Kelvin pasan a llamarlas, con los mismos bits.
     Se borran `muscle_material_state` y `visco_plastic_state_<k>`: el estado ya no tiene
     `n_branches`. Esto reemplaza D-018.14b.
   - (f) Etapa C aplicada, sólo TL: UL y log espacial necesitan R para la rotación ΔR de `strain_p`,
     y log material la usa en `kin_to_cauchy`.
     - Hay una función de familia nueva, `kin_update_norot`. TL/UL/SL la implementan con
       `kin_finite_update_norot`, que deja R = I; log material y pequeñas deformaciones la reenvían a
       `kin_update`.
     - Los autovalores salen de `sym_eigenvalues`, que va por el mismo camino que `sym_eigen`, así que
       `status` y el resto del estado dan los mismos bits.
     - El kernel usa `kin_update_norot` salvo que `material_kin_rotation(mat)` sea verdadero.
   - (g) Aclaración de D-018.16b (decisión del usuario): los argumentos `optional` están prohibidos sólo
     en las rutinas host que lanzan regiones target (API por lotes), donde se resuelven en el host. Los
     procedimientos `@:DEVICE()` llamados desde dispositivo pueden tenerlos: hay 20 hoy y pasan en los
     tres targets. No se agrega lint.
   - (h) Etapa D: `tools/kernel_resources.sh` mide los recursos por kernel de material, en amdgcn a
     partir del asm GCN y en spir64 a partir de los dumps de IGC. Resultados del 2026-11-03:
     - amdgcn: VGPR 48 / AGPR 24 / SGPR 62 en todos los kernels de lote. Las funciones de punto no se
       inlinean y llevan pila de 9.5–27 KB por work item.
     - spir64: spill sp 0–4.2 KB y dp 9.9–37.7 KB, con dp emulado.
     - nvptx no se mide porque falta el `ptxas` de CUDA. La lista de exclusiones de GPU pasa a
       `tools/gpu_skip_tests.sh`.
8. **Paso 6, benchmark (2026-11-03):** `benchmarks/gpu/bench_batch_gpu.fypp`, en sp y con
   `muscle_update_<m>_dev` sobre datos residentes. La tabla está en `benchmarks/README.md`.
   - Sólo cut_vm_bilinear y cut_yld2004_ludwik corren en Release en la UHD 770:
     - cut_vm: 2–3e8 puntos/s, ~33–41× el CPU de 32 hilos;
     - cut_yld2004: ~2.2e6 puntos/s, 0.5–0.8× el CPU de 32 hilos.
   - Las transferencias de 1e6 puntos tardan ~12 veces el kernel de cut_vm: con datos residentes no se
     transfieren por paso (D-008).
   - El chequeo de GPU contra host se hace dentro de 43 ε, `TOL_DEVICE_sp` = 64. Los puntos que en GPU
     hacen una iteración de Newton más o menos (≤ 0.4 %) se cuentan aparte, sin fallar: el benchmark
     no reemplaza a los tests target.
9. **Cierre de la Fase 8 (2026-11-04):** los tests target de materiales y familias comparan cada bloque
   (tensión, tangente, strain_p, ep, strain_e, h, f, gradiente, hessiana) con su propia escala.
   Antes, la escala común era la del tangente (~2e5), que en sp dejaba sin comprobar la tensión y la
   deformación plástica.
   - Para strain_p y ep la escala es max(|εp|, |ε total|) del punto (decisión del usuario), porque
     εp = ε − C⁻¹:σ cancela. En la GPU Intel daba 84–113 ε contra 64 ε en un punto apenas plástico.

## D-020 — Fase 9: legibilidad y mantenibilidad («FYPP mínimo»)
**Estado:** Aceptada (2026-11-04, decisión del usuario)
**Contexto:** al cerrar la Fase 8, el usuario observó que se abusó de FYPP y se perdió la esencia de
Fortran: macros como `MODEL_FUNCTION`, `MODEL_PARAMS_TYPE` o `MODEL_INIT` generan las cabeceras de las
funciones, los tipos y sus cierres a partir de metadatos de Python (`muscle_meta.py`), de modo que una
plantilla de 48 líneas no muestra el tipo, las firmas, los `intent` ni los `end ...`. Para entender un
modelo hay que leer tres archivos, y los errores de compilación apuntan a líneas que el autor nunca
escribió. Es sobreingeniería respecto de lo que se necesitaba (sp/dp, 2D/3D y despacho estático).
**Decisión:**
1. FYPP se usa sólo para lo que Fortran no puede hacer: instanciar por kind y dimensión,
   interruptores de build, código idéntico sin lógica (`@:DEVICE()`) y la generación de un módulo por
   material del registro. Tipos, firmas, declaraciones, cuerpos y cierres se escriben en Fortran.
2. El criterio está en `.claude/rules/fypp-templates.md` («FYPP mínimo»). El código nuevo lo cumple desde
   ya. El existente se reescribe en la Fase 9.
3. Los metadatos van en la dirección contraria: el Fortran es la fuente y el registro de Python se
   comprueba contra lo que el Fortran declara (test), y se usa sólo donde hace falta generar algo.
4. **La Fase 9 pasa a ser sólo de legibilidad y mantenibilidad**, sin funcionalidad nueva. Los
   pendientes de las Fases 7–8 (FFT, ejecución en NVIDIA/AMD, spill, 2D, etc.) quedan como «Pendientes
   fuera del plan» en PLAN.md, a pedido del usuario.
5. Se itera con el usuario: se parte por un piloto (`muscle_hard_swift`), se revisa cómo quedó y se
   ajusta el criterio antes de seguir con las demás familias.
6. Red de seguridad: los goldens (mismos bits en dp) y los tests target. Un cambio de bits es una
   decisión aparte.
**Consecuencias:** se pierde parte de la unificación automática (por ejemplo, el orden de props de
`mat_init` deja de generarse de una tabla única y pasa a comprobarse con un test). A cambio, un modelo
se escribe y se lee en un solo archivo.

**Enmienda (2026-11-04, tras revisar los puntos estrictos con el usuario):**
- La regla se afloja en cuatro puntos, que están en `.claude/rules/fypp-templates.md`:
  1. se permite el texto fijo con sustitución de nombres, aunque contenga funciones completas
     (`TENSOR_COMMON_PROCEDURES`), y se prohíbe armar declaraciones a partir de metadatos o lógica
     (`MODEL_FUNCTION`): el criterio es dónde vive la información;
  2. se permiten expresiones como argumento de macro (`FD_*`), porque reemplazan a los closures;
     las sentencias y bloques siguen prohibidos;
  3. se permite un nivel de `#:include` para el cuerpo de un solver compartido por materiales, porque
     Fortran no instancia un cuerpo para tipos distintos sin plantillas y el despacho dinámico está
     prohibido en GPU;
  4. no se exige un test que lea Fortran desde Python: el compilador verifica los nombres que asigna
     `mat_init`, y «el Fortran es la fuente» pasa a «sin información duplicada que el compilador no
     pueda verificar».
- El alcance de la Fase 9 incluye tensores, operadores y math (decisión del usuario), con el criterio
  laxo: lo que sea texto fijo con sustitución de nombres se conserva.

**Registro de la ejecución (2026-11-04, noche; el usuario delegó las decisiones menores):**
- **Piloto aprobado por el usuario** (hard swift/bilinear + `muscle_hard_laws`): tipo, firmas, cuerpos y
  cierres en Fortran, `#:for k in REAL_KINDS` por bloque (tipos, `public`, funciones), `@:DEVICE()` justo
  después de `implicit none`, `use` e `interface` de la familia escritos a mano con un `#:for k`. Agregar
  una ley = añadir su nombre a los `use` y a las interfaces de la familia (el compilador lo verifica).
- **Red de seguridad** (`tools/gen_snapshot.sh`): el `.f90` generado, normalizado (sin `#line`,
  comentarios, espacios, continuaciones; listas de nombres una por línea), debe ser igual antes y después
  salvo el orden de las líneas (REORDERED, aceptado: el `public` queda agrupado por kind); la tabla de
  símbolos `nm` idéntica. Más los goldens dp bit a bit y el `check.sh` completo.
- **Hecho (un commit por unidad):** hard, elas, vp/os, visco, yield (incluida la evaluación conjunta a
  mano), kin, y los cinco cuerpos de solver sin `SOLVE_DUMMIES` (firma de `SOLVE` escrita en cada cuerpo).
  Poda: borradas `muscle_models_common.fypp`, todas las macros de contrato y 13 funciones de
  `muscle_meta.py`; los modelos de prueba de los tests se reescribieron a mano. Cifras
  (`tools/fypp_metrics.sh`): llamadas a macros prohibidas 207 → 0; `include/` 1190 → 769 líneas;
  `muscle_meta.py` 2467 → 2287 líneas (111 → 98 funciones).
- **Se conserva, por la regla laxa:** `muscle_meta.py` como datos (`MODEL_PARAMS`, `MODEL_INITS`,
  registro de materiales, `MATERIAL_SOLVERS`, `material_*`, `model_*` de nombres) para generar el módulo y
  la tabla de props de cada material; `ModelFamily`/`ModelFunc` los usan sólo `tests/gpu/target_cases.py`
  y `test_family_target`. Los nombres de `MODEL_PARAMS` se comprueban contra el tipo escrito a mano
  (`tests/tools/test_muscle_model_params.py`).
- **Deuda anotada:** `MAX_VISCO_BRANCHES = 10` está como literal en `muscle_visco_types.fypp` y en
  `muscle_meta` (lo usa `muscle_materials`); campos sin consumidor de `ModelFunc` (`deriv`, `default`) y
  `ModelFamily` (`fd_scale`, `fd_lower`); `model_params` sólo la usan los tests.
- **Corregido en el camino:** `muscle_yield_druckerprager` declaraba las tolerancias `sp` sin guarda de
  kind (rompía el build `-DMUSCLE_REAL_KINDS=dp` en Release); lo detectó `check.sh`.
- **Intermitente de IGC:** SIGSEGV del JIT de la Intel en un kernel de yld2004 una vez durante `check.sh`
  (pasa 3/3 al repetirlo); en PROBLEMAS.md.
- **Revisión final de la Fase 9 (migration-reviewer, 2026-11-04):** aprobada con cambios menores, sin
  regresión numérica ni de build (181/181 en `sp;dp` y 149/149 con `-DMUSCLE_REAL_KINDS=dp`).
  - **Materiales (E5): se quedan como están.** `src/materials/muscle_material*.fypp` y los helpers
    `material_*` de `muscle_meta.py` generan un módulo por entrada del registro (tipo del material,
    tabla de props, APIs de punto y lote): es la generación que la regla permite porque Fortran no puede
    declarar un módulo por entrada. Los candidatos a mejorar (queda como deuda, a pedido del usuario):
    `material_init_call`, `material_prop_check` y `material_domain_checks` arman sentencias Fortran en
    Python.
  - **Criterio laxo, deuda explícita (E6):** `TENSOR_COMMON_TBP` (arma resultado/forma de `vals` desde
    listas y `layout()`), `OP_USES`/`OP_INTERFACES` y los `init2_*_tbp` (lista de argumentos desde
    `layout()`). Las firmas de los seis módulos de operadores sí se escribieron a mano.
  - Corregidos tras la revisión: include del tangente de closest point a un solo nivel, `muscle_fd` movido
    a `tests/common` (sólo lo usan tests), y el test de `MODEL_PARAMS` ahora compara también tipo y
    valor por defecto, las listas de las familias y `MAX_VISCO_BRANCHES`.
- **Investigación de la alternativa D (tipos vacíos en lugar de condicionales de variante), 2026-11-04:**
  aplicada de verdad a VISCO y a KIN en worktrees; goldens dp idénticos, 181/181, sin costo de compilación,
  +8.6 % de librería; pero −34 % de `#:if` a cambio de +865 líneas, 64 específicos por pareja generados
  desde metadatos (contrario a D-020) y funcionalidad nueva (kin + visco). **No se adopta por ahora**; el
  parche queda en `build-snapshots/d_visco_kin.patch`. Análisis completo y plan de mejora de la
  comprensión: `docs/fypp/ANALISIS_COMPRENSION.md`.

## D-021 — Goldens con tolerancia por categoría (2026-11-08)
**Contexto:** los goldens (`tests/reference/`) se capturaron para migrar el código OO a FYPP bit a bit. Con
las Fases 0–9 cerradas ese objetivo se cumplió; la comparación bit a bit fallaba con otros flags
(`Profile_unittests`: `kin_golden` 4e-16, `math_golden_derivatives` 2.4e-13) y bloquearía optimizaciones
legítimas. Decisión del usuario: los goldens deben comprobar la funcionalidad, no los bits.
**Decisión:**
1. `golden_check` compara con tolerancia relativa por categoría, respecto del mayor valor real del
   registro: álgebra directa 1e-13 (por defecto), diferencias finitas 1e-9, solvers iterativos 1e-9
   (10 × `NEWTON_TOL_dp`); en los registros de solver, `status` exacto e iteraciones ±1. Un NaN coincide con
   cualquier NaN; un NaN de un solo lado nunca está dentro de la tolerancia.
2. Modo estricto opcional `MUSCLE_GOLDEN_STRICT=1` (bit a bit, sólo con sentido en gfortran Debug) y modo
   informe `MUSCLE_GOLDEN_REPORT=1`.
3. El nombre «golden» se mantiene por ahora; el renombre a «reference» y el reordenamiento de los tests
   quedan para más adelante (ESTADO_OPTIMO, 3.8).
4. Tests de mutación: `*_golden_mutation` perturba un parámetro en 1e-6 relativo y debe fallar;
   `*_golden_mutation_strict` perturba 1 ulp con el modo estricto. (Antes: 1 ulp en modo normal.)
5. El driver de los goldens de operadores (`ops_golden_cases.fypp`) usa la rutina central en lugar de su
   copia propia de la lectura y la comparación.
**Calibración (VERIFICADO, máximos medidos):** álgebra 2.0e-14 (tangente corotacional, cpb06ex2),
diferencias finitas 3.1e-11, solver 4.7e-13, tangente numérica de solver 1.2e-12, status/iteraciones sin
diferencias, en `Profile_unittests` y Release (-O3). Debug, Release y `Profile_unittests`: 186/186 tests;
Debug con `MUSCLE_GOLDEN_STRICT=1`: los 23 tests de goldens pasan bit a bit.
**Fuera de la configuración acordada:** con FMA (`-march=native -O3`) fallan tests por razones que la
tolerancia no debe tapar (PROBLEMAS, «Tests»): registros cuyo valor exacto es 0 (sin escala), cantidades no
únicas (autovectores con autovalores repetidos), casos mal condicionados y la tangente numérica en un punto
no suave. Quedan documentados para rediseñar esos tests.
- **Repetición aceptada y explicitud (decisión del usuario, 2026-11-08):** se mantienen escritas a mano, aunque se
  repitan, la evaluación conjunta por defecto de los criterios de fluencia (5 copias de 36 líneas que sólo
  cambian el nombre del modelo) y la firma de `SOLVE` con su preámbulo en cada cuerpo de solver: cada archivo
  se lee completo. Los módulos de familia siguen listando los modelos de forma explícita (`use`, `public`,
  `interface`), sin generarlos con `#:for`; la prueba del recién llegado mostró que agregar un modelo así es fácil.
- **Hallazgo tardío de la Fase 9 (2026-11-08):** `muscle_kin_finite.fypp` seguía generando 24 funciones (medidas
  de deformación, conversiones, tangentes, rotaciones) a partir de tablas de Python con expresiones Fortran como
  datos, el patrón que D-020 prohíbe; no se detectó porque no usaba las macros `MODEL_*` que medía
  `tools/fypp_metrics.sh`. Se reescribió a mano (929 → 1288 líneas; sólo quedan como `#:set` los umbrales por
  kind `EIG_MIN` y `LOG_SERIES`, que son datos). Lección: la métrica de «macros prohibidas» no cubre la lógica
  inline (`#:for` sobre tablas con código); revisar a ojo los `#:set` de las plantillas.

## D-022 — Todos los inicializadores de modelos devuelven `status` (2026-11-08)
**Contexto:** el inventario de convenciones (ESTADO_OPTIMO, 3.6) encontró que los inicializadores de visco
devolvían `status` y los de elasticidad y fluencia no. **Decisión del usuario:** agregar `status` a todos.
**Hecho:** `elas_linear_init`, `yield_cpb06_init`, `yield_cpb06ex2_init`, `yield_druckerprager_init` y
`yield_yld2004_init` reciben `integer, intent(out) :: status` como último argumento (hoy siempre `STATUS_OK`:
no validan nada; las validaciones quedan para la etapa de robustez). `MODEL_INITS` los marca con status, así que
`mat_init_<name>` lo pasa y lo comprueba como con visco. Cambia la API pública: quien llame a estos cinco
inicializadores debe pasar `status`. Sin cambio numérico (goldens iguales); los módulos generados cambian sólo en
la firma, la asignación, el `use`, la llamada con `status=status` y la comprobación en `mat_init`.

## D-023 — Tests unitarios en vez de referencias; criterio de mutaciones (plan R, 2026-11-09)
**Contexto:** los 22 tests «golden» (~8 600 registros) se capturaron para migrar bit a bit; sólo detectan
cambios, no dicen si el resultado es correcto. **Decisiones del usuario:** (1) se acepta un mínimo de
referencias donde no hay verdad independiente; (2) **criterio de mutaciones**: una referencia sólo se borra si
los tests unitarios detectan todas las mutaciones del código que ella detecta; (3) se hace todo el plan R
(ESTADO_OPTIMO, Bloque R); (4) se renombra «golden» → «reference».
**Herramienta:** `tools/mutation_check.py <area>` (áreas en `tests/mutations/<area>.toml`): aplica una a una
mutaciones de las fuentes (operador binario, literal real, subíndice, relacional; muestreadas con semilla o
todas, más las escritas a mano), recompila un build dp Debug y reporta qué grupo las detecta. Se aplicó con
**todas** las mutaciones de cada área (≈ 3 600), no con una muestra.
**Resultado:** quedan 3 tests de referencia con 83 registros: `math_reference` (6: autovectores elegidos en
empates exactos, elección no especificada; la rama `|1 - d| <= EPS` de `eigenvals`, PROBLEMAS) y las secuencias
reducidas de `closest_point_time` (50) y `closest_point_perzyna` (27: amortiguamiento, búsqueda lineal y
función de mérito del Newton, sin verdad independiente). Todo lo demás lo cubren tests unitarios nuevos o
ampliados (ESTADO_OPTIMO R1–R6). API renombrada: `muscle_test_reference` (`reference_init/check/finish`,
`REFERENCE_TOL_*`), `MUSCLE_REFERENCE_STRICT/REPORT`, `*_reference_mutation`, `muscle_reference_test` en CMake;
`mat_sequence_common.fypp`, `case_params.py` (`CASE_PARAMS`), `solver_case`, `muscle_test_solver_sequence`.
**Consecuencias:** un modelo o solver nuevo lleva tests unitarios y el chequeo de mutaciones de su área, no un
golden; un material nuevo del registro de prueba entra al test de secuencia de su solver con `solver_case(0,
...)`. Etiquetas de ctest: `kinds`, `legacy`, `reference`, `target`. Hallazgos registrados en PROBLEMAS:
`check_approx` y `.approx.` aceptaban Inf (corregidos), y quedan marcados sin corregir la rama de `eigenvals`, el jacobiano de
`closest_point_2` sin factor 2 de corte y la no convergencia de `closest_point_time` + JC con poca sobretensión.

## D-024 — Se retira el pack/unpack genérico de `muscle_plastic_state` (2026-11-09)

**Contexto:** `plastic_state_pack/unpack` (`PLASTIC_STATE_SIZE = 13`: tensión, deformación plástica, εp) era la
traducción de `Plastic_material_history%pack_to_fea/unpack_from_fea` (Fase 5). Desde D-018.7 cada material
tiene su propio pack (`mat_pack_<name>`, `MAT_<NAME>_NSTATE`: deformación plástica, εp y el estado viscoelástico,
sin la tensión, que va en `sig`), que es el contrato documentado en `pages/integration.md` y `pages/migration.md`.
El genérico quedó sin uso (sólo su test) y su documentación lo presentaba como «el» layout del array de
historia FE (re-análisis de comprensión, `REANALISIS_COMPRENSION.md`).
**Decisión del usuario:** opción (a): se borran `plastic_state_pack/unpack` y `PLASTIC_STATE_SIZE`; se conserva
el tipo `plastic_state_<k>` (estado en memoria de todos los kernels). No cambia ningún material ni el layout de
`hsv`. El test `plasticity-plastic_state_kinds` comprueba ahora los valores por defecto y la copia en un
procedimiento `@:DEVICE()`; el layout de los materiales lo comprueban los tests de `tests/materials/`.

## D-025 — Se retiran los 38 tests heredados `.f90`; nombres de tests espejo de `src` (2026-11-10)

**Contexto:** re-análisis de la calidad de los tests (`REANALISIS_TESTS.md`): con `mutation_check --samples all`
en todas las áreas (≈ 4 300 mutaciones, los heredados como grupo «referencia»), los heredados sólo detectaban 14
mutaciones que los demás tests no detectaban (normalización de CPB06, C′ de CPB06ex2, `kin_pull_back_tangent`);
los tests unitarios agregados en el commit `6723289` las detectan todas. Los heredados eran 9 650 líneas con 49 %
en bloques repetidos y la regla «no se mueven ni se reescriben» de la migración.
**Decisión del usuario:** (1) se retiran los 38 tests de la etiqueta `legacy` (tipos de tensores 17, incluidos los
2 de OpenMP; operadores 5; fluencia 6 y su biblioteca `yield_test_numeric`; endurecimiento 4; elasticidad 2,
incluido el de OpenMP; math 2; viscoplásticas 1; cinemáticas 1), criterio de D-023. El uso en hilos lo cubren
`materials-mat_batch_openmp`, los tests target y el lint/auditoría de kernels (sin `save`). Desaparece la etiqueta
`legacy` (quedan `kinds`, `reference`, `target`). (2) Nombres: los tests de `src/<ruta>/muscle_<x>.fypp` son
`tests/<ruta>/test_muscle_<x>[_<tema>].fypp` (siempre con `muscle_`); un test de varios módulos lleva el de su
tema (`test_muscle_material_<solver>`, `test_muscle_fypp_smoke`). Se renombraron 44 archivos con `git mv`; los
nombres de ctest (`<carpeta>-<nombre>`) no cambian, así que los filtros `-R` y las áreas de `mutation_check`
siguen valiendo.

## D-026 — Directivas FYPP indentadas al nivel del código que controlan (2026-11-11)

**Contexto:** las ~3 000 directivas de control de las plantillas estaban en la columna 0, lo que corta la lectura
del Fortran (re-análisis de convenciones, tarea V9). FYPP 3.1 acepta espacios antes de una directiva y borra la
línea entera al preprocesar, así que su sangría no llega al código generado.
**Decisión del usuario:** una directiva de control (`#:if`, `#:for`, `#:set`, `#:assert`, `#:call`, `#:block`…)
toma la sangría de la línea de código que le sigue; `#:elif`, `#:else` y el cierre, la de su apertura. El
contenido **no** gana un nivel extra (opción A): la sangría sigue mostrando el anidamiento del Fortran, el
generado no cambia y las líneas no se alargan. Quedan en columna 0 `#:include`, `#:def`/`#:enddef`, la guarda más
externa de un archivo entero (p. ej. `#:if defined('MAT')` de un cuerpo incluido) y los comentarios `#!`.
Aplicado a las 119 plantillas de `src/`, `include/`, `tests/` y `benchmarks/` con un script de una sola vez
(3 164 líneas, sólo espacios iniciales); `gen_snapshot.sh` idéntico y el Fortran generado de los tests idéntico.
Regla en `pages/conventions.md` y `.claude/rules/fypp-templates.md`.

## D-027 — Módulos de las familias `os`, `elas` y `yield` con el prefijo de sus funciones (2026-11-11)

**Contexto:** re-análisis de convenciones (V6, I6): tres familias no seguían la regla «la familia `x` vive en
`muscle_x_<modelo>` y `muscle_x_laws`», y eso confundió a la prueba del recién llegado (ley Perić).
**Decisión del usuario:** renombrar archivos y módulos, **sin alias** de compatibilidad (la API FYPP no se publicó:
vive en esta rama sin integrar; `main` es el código OO anterior):

| Antes | Ahora |
|---|---|
| `muscle_vp_overstress_laws` | `muscle_os_laws` |
| `muscle_vp_perzyna`, `muscle_vp_chaboche` | `muscle_os_perzyna`, `muscle_os_chaboche` |
| `muscle_elasticity_laws`, `muscle_elasticity_linear` | `muscle_elas_laws`, `muscle_elas_linear` |
| `muscle_visco_frozen` | `muscle_elas_frozen` (sigue en `src/viscoelasticity/`) |
| `muscle_yield_criteria` | `muscle_yield_laws` |
| `muscle_anisotropic_yield` | `muscle_yield_anisotropic` |

Las carpetas no cambian. Desaparece el caso especial `MODEL_MODULES` de `muscle_meta.py` (el módulo de un modelo es
siempre `ModelFamily.module`). Los tests siguen D-025 (`test_muscle_elas_laws_kinds`, `test_muscle_yield_laws_kinds`,
`test_muscle_os_chaboche`); los nombres de ctest no cambian. Verificado: el Fortran generado y la tabla de símbolos son
idénticos a los de antes con los nombres cambiados. Los documentos anteriores de `docs/fypp/` conservan los nombres de
su fecha.

## D-028 — Autoproyecciones robustas en math; rotación de Jacobi sin desborde (2026-11-11)

> **Reemplazada en parte por D-032 (2026-11-12):** `eigenprojections`/`eigenvals_refined` siguen siendo los genéricos
> públicos, pero sobre `spectral_decomposition`; `jacobi_band`, `jacobi_eigen` y `JACOBI_GAP_LO/HI_<k>` se retiraron. La
> tangente sin desborde de (2) sigue viva en la rotación plana de `spectral_decomposition`.

**Contexto:** revisión de las auxiliares privadas de `muscle_kin_finite` (la de `is_identity`, D-011): las rutinas
de autovalores y autoproyecciones de un tensor simétrico (`sym_eigen`, `sym_eigenvalues`, `jacobi_band`,
`jacobi_eigen`, D-018.19a) son álgebra general, no cinemática.
**Decisión del usuario:** (1) se mueven a `muscle_math_spectral_derivs` como genéricos públicos `eigenprojections(s,
eig, proj)` y `eigenvals_refined(s, eig)` (las de Jacobi quedan privadas); las constantes `KIN_JACOBI_GAP_LO/HI_<k>` de
`muscle_kinds` pasan a `JACOBI_GAP_LO/HI_<k>`, sin alias; la copia de Jacobi arma la matriz con la asignación
`ten_3D2O = ten_3D2Osym` y `VEC9_TO_MAT33` (mismos valores que el antiguo `mat33`). Test nuevo
`math-math_spectral_projections` con verdad en precisión cuádruple (Q diag(λ) Qᵀ conocidos): autovalores, cada
proyección dentro de eps/gap (la forma cerrada, eps/gap², no lo cumpliría), sumas, ortogonalidad, pares cercanos y
repetidos arriba, abajo y al medio, dos rotaciones y escalas 1e3 y 1e-3. (2) **Corrección** encontrada por ese test:
la rotación de Jacobi calculaba `theta = (m(q,q) - m(p,p))/(2 m(p,q))` y sólo saltaba `|m(p,q)| <= tiny`; en sp, con
autovalores ~1e3, `m(p,q)` cerca de `tiny` hace desbordar theta (excepción de punto flotante; Inf sin trampa). Ahora,
para theta > 1e15, `t = m(p,q)/(m(q,q) - m(p,p))` sin formar theta (el mismo valor que el `0.5/theta` anterior, sin
desborde). Cambia sólo el último bit de t en esas rotaciones (ángulos ~1e-15); los tests de cinemática (verdad en
precisión cuádruple) siguen en verde. En la cinemática en sp el desborde podía darse con estiramientos grandes.
**Ampliación (2026-11-11, misma revisión):** también salen de `muscle_kin_finite` a `muscle_math_operations`
`polar_rotation(F)` (rotación de la descomposición polar F = R U por Newton escalado; antes sólo existía en sp, ahora
en todos los kinds) y `log_divided_difference(a, b)` = (ln a − ln b)/(a − b) con su serie cerca de a = b (antes
`log_ratio`; el umbral `LOG_SERIES` por kind se mueve con ella). Test `math-math_polar_log` con verdad en precisión
cuádruple. Resultados de la cinemática sin cambios (mismo código).
**Ampliación 2 (2026-11-11, opción B del usuario):** las conversiones entre tensor y matriz 3x3 de `muscle_kin_finite`
(`mat33`, `voigt6`, los índices escritos a mano del triángulo superior en `kin_pk1_to_pk2`/`kin_pk1_to_cauchy`) y la
macro `VEC9_TO_MAT33` pasan a funciones libres públicas de los tipos de tensores (`muscle_tensor_functions`):
`to_matrix(a)` (`2Osym` y `2O`, 2D y 3D; en 2D los acoplamientos fuera del plano valen 0) y `from_upper(m)` (sólo
`ten_3D2Osym`, genérico en kind: en 2D no se distinguiría por el argumento y no hace falta hoy). `from_upper` devuelve un
tensor, no un arreglo de 6 valores, para no exponer el orden Voigt a quien lo usa; lee sólo el triángulo superior (la
parte simétrica (m + mᵀ)/2 es otra operación). Son copias: código generado distinto sólo en `kin_finite`, las dos de
math y los tipos 2O/2Osym, y resultados iguales bit a bit (tests y referencias estrictas). `VEC9_TO_MAT33` se borró
(sin usos); `MAT33_TO_VEC9` queda (un 2O no tiene `from_matrix`). Tests en `tensors-tensor_functions` (accesores con
nombre en su entrada de la matriz, ceros en 2D, `square`/`transpose` contra `matmul`/`transpose` de la matriz,
`from_upper(to_matrix(a)) = a`, triángulo inferior ignorado) y en los tests `target` de tensores; mutaciones: 2/2 de la
herramienta y 5/5 de índices hechas a mano (los índices los genera FYPP y la herramienta no los muta).

## D-029 — `src/math/` ordenada por tema y por capa (2026-11-11)

**Contexto:** `REANALISIS_MATH.md`: los nombres de los módulos de math no decían lo que contenían (`operations` era
un cajón; `spectral_derivs` tenía también la descomposición, Jacobi y una utilidad de bits; `derivatives` sólo
`dsquare`), lo espectral estaba partido en dos módulos y las utilidades de dispositivo vivían en módulos ajenos.
El usuario pidió hacer la opción C (unificar los algoritmos espectrales, `PLAN_ESPECTRAL.md`) con el criterio de que
el kernel no crezca mucho y de que, **ante todo, la carpeta quede ordenada y se entienda a primera vista**; lo que
no se pueda unificar barato queda separado pero ordenado. Por eso la fase B (orden) va antes que la unificación.
**Decisión del usuario (fase B, sin alias, como D-027; resultados idénticos bit a bit):**
- `muscle_math_fp` (nuevo): `QUIET_NAN` (de `inverses`) y `fp_exponent` (de `spectral_derivs`), reemplazos de
  IEEE/intrínsecos para el dispositivo; bajo los tensores.
- `muscle_math_eigen` (nuevo): `eigenvals` (de `operations`), `spectral_decomposition`, `eigenprojections`,
  `eigenvals_refined` y el Jacobi privado (de `spectral_derivs`).
- `muscle_math_spectral_derivs`: derivadas (`dEigenvalues_dTensor`, `d2Eigenvalues_dTensor2`, `spectral_gradient`,
  `spectral_hessian`) y `dsquare` (se retira `muscle_math_derivatives`).
- `muscle_math_operations` → `muscle_math_matrix_functions` (`polar_rotation`, `log_divided_difference`); el nombre
  `muscle_math_tensor_functions` se descartó por parecerse a `muscle_tensor_functions` (pregunta al usuario).
- Include `muscle_math_lu_inverse.fypp` → `muscle_math_lu_bodies.fypp` (tiene también el cuerpo del solver).
- Estilo: palabras clave en minúscula en `inverses` (los nombres `M33INV`, `AINV`, `OK_FLAG`, `KAPPA` se conservan),
  sangría y `<=` en `eigenvals`.
- Tests espejo: `math-math_inverses`, `math-math_fd_known_functions` (las diferencias finitas sobre funciones
  conocidas; el test de `dsquare` pasa a `math-math_spectral_cases`, ahora en sp y dp), `math-math_eigen_eigenvals`,
  `math-math_eigen_projections`, `math-math_matrix_functions`.
- `pages/math.md`: las dos capas (bajo y sobre los tensores) y la tabla «necesito X → módulo Y».
`muscle_math_eigen` usa `dEigenvalues_dTensor` (las autoproyecciones de Cayley-Hamilton de `eigenprojections`):
la dependencia eigen → spectral_derivs desaparece si la fase F2 de `PLAN_ESPECTRAL.md` unifica la cinemática.
Verificación por paso: código generado normalizado igual línea por línea salvo el andamiaje de los módulos
(`gen_snapshot`), ctest 133/133, referencias estrictas, mutaciones de `dsquare` 45/45 desde su nuevo test.

## D-030 — Sin temporales de tamaño variable en código de dispositivo; `NORM_INF` (2026-11-12)

**Contexto:** al reemplazar `scale()` por `fp_scale` (`PLAN_ESPECTRAL.md`, problema de IGC con la emulación FP64,
D-031) tres kernels sp de material (`tm_jc_cpb06_ludwik`, `pz_cha_yld2004_ludwik`,
`pz_cpb06ex2_bilinear`) perdían el dispositivo, como en el intento de D-019.6. Diagnóstico (build sólo sp, sin dp
ni emulación en la imagen): el fallo seguía con 1 work item, `-ze-opt-disable` y la fusión de EUs apagada;
`IGC_StackOverflowDetection=1` informa «Stack overflow detected!» y con más memoria privada por work item pasa.
Causa: `COND_INF` calculaba `maxval(sum(abs(A), dim=2))` sobre un `A(:,:)` de forma asumida; en el dispositivo el
temporal de `sum(..., dim=2)` es un `alloca` de tamaño dinámico (el único de la imagen) que IGC no puede acotar. Con
stack calls en el kernel (las de la emulación FP64 de `scale()`) IGC reserva 1,4 MB por hilo y alcanza; sin ellas
reserva 4 KB por work item y el kernel la desborda. La misma expresión estaba escrita 6 veces (`COND_INF`,
`M33INV`, `M44INV`, el cuerpo del solver LU con `KAPPA`).
**Decisión del usuario:**
- `NORM_INF_<k>(A)` en `muscle_math_inverses` (genérico `NORM_INF`): \( \|A\|_\infty \) con bucles explícitos,
  cada fila sumada de izquierda a derecha (el orden de `sum(abs(A), dim=2)`: mismos bits en CPU sin NaN), sin
  temporales; NaN en cuanto una suma de fila es NaN. Esto corrige un error latente: `maxval` de gfortran salta las
  filas NaN, así que `M33INV`/`M44INV` aceptaban la inversa adjunta con un NaN en una fila (κ finito) en lugar de
  recurrir a LU (`PROBLEMAS.md`, test `test_adjugate_nan`); `COND_INF` da NaN si una fila de `A` o de su inversa lo
  es. Reemplaza las 6 apariciones; `muscle_math_lu_solve` la importa (dependencia nueva dentro de la capa baja de
  math, sin ciclo).
- Regla (`gpu-static-dispatch.md`): en código de dispositivo no hay arrays temporales de tamaño conocido sólo en
  ejecución (reducciones con `dim=` o expresiones de arrays sobre argumentos de forma asumida): bucles explícitos.
  Una comprobación automática (buscar `alloca` dinámicos en las imágenes SPIR64 de la auditoría) queda propuesta.
**Verificación:** ctest 133/133 (referencias incluidas: mismos bits); tests nuevos `test_norm_inf` y
`test_adjugate_nan` (falla con la norma anterior) en
`math-math_inverses` (valores exactos a mano, fila mayor primera/última/al medio, empates, rectangular, sin filas, NaN
e Inf en cada fila, y bit a bit contra `maxval(sum(abs(A), dim=2))` en matrices aleatorias); mutaciones de
`NORM_INF` 5/6 (la sobreviviente, `<=` → `<`, es equivalente: en un empate asigna el mismo valor). En la GPU Intel,
con `fp_scale` (D-031) los tres kernels pasan, y con las dos correcciones juntas vuelven a pasar 8 kernels sp
excluidos (closest point, closest point 2, closest point time y Perzyna; no se midió cuántos por cada una).

## D-031 — `fp_scale` en lugar de `scale()` en el código de dispositivo (2026-11-12)

**Contexto:** los candidatos de Jacobi de `PLAN_ESPECTRAL.md` (fase F0) daban resultados erróneos en la GPU Intel.
Investigación (reproductores e informe en `docs/fypp/igc_mre/`): ifx compila `scale()` sobre `real32` con
operaciones dp (`for_scale4_v`), así que un kernel sp llama a la emulación FP64 de IGC; con esas llamadas dentro de
una rama divergente y arreglos locales indexados con tablas `PARAMETER`, cuando sólo uno de los dos hilos SIMD8 de
una pareja de EU fusionadas ejecuta la rama, el otro devuelve valores erróneos. El mismo código máquina es correcto
con la fusión de EUs desactivada; se reproduce con lo último publicado (IGC 2.42.6, NEO 26.40). D-019.6 había
mantenido `scale()` porque su reemplazo hacía perder el dispositivo; la causa de eso era el temporal de `COND_INF`
(D-030), no el reemplazo.
**Decisión del usuario:**
- `fp_scale_<k>(x, n)` en `muscle_math_fp` (genérico `fp_scale`, `elemental`): \( x\,2^n \) con operaciones enteras
  sobre los bits IEEE, redondeo al par más cercano; bit a bit el resultado IEEE (subnormales, desborde a Inf,
  subdesbordamiento total, ceros, Inf y NaN sin cambio). No usa dp ni depende de `fp-model` (una versión con
  productos por potencias de 2, al estilo de `scalbnf` de musl, cambia bits con la reasociación de `-fp-model fast`
  de ifx en los casos extremos).
- Reemplaza las 20 llamadas a `scale()` de `muscle_math_eigen` y de los criterios cpb06, cpb06ex2 y yld2004.
- Lint `scale` en `tools/check.sh` (como `exponent`): `scale()` prohibido en el código de kernels.
- La auditoría SPIR64 (`tools/audit_kernels.sh`) ya no permite `for_scale*_v`.
- Los reproductores y el informe del error de IGC quedan en `docs/fypp/igc_mre/` (para reportarlo a Intel y volver a
  probar con drivers nuevos).
**Verificación:** `fp_scale` = `scale` bit a bit en 176 millones de casos en el host (sp y dp; gfortran, e ifx con
`-no-ftz`: ifx a -O2 lleva los subnormales a cero); test `fp_scale = scale` en `math-math_kernels_target` (valores
especiales, subnormales con todos los casos de redondeo, potencias que llevan al rango subnormal bit a bit, desborde
y subdesbordamiento total) y mutaciones de `fp_scale` 14/14. ctest 133/133 (mismos bits). En la GPU Intel, los 40
tests target pasan y los 8 kernels sp excluidos de D-030 vuelven a pasar (medido con las dos juntas); los
reproductores dan 0 errores con
`fp_scale` y la imagen ya no necesita FP64.

## D-032 — Una sola descomposición espectral: K (Kopp mejorado) en `spectral_decomposition` (2026-11-12)

**Contexto:** `PLAN_ESPECTRAL.md` (opción C de `REANALISIS_MATH.md`): hay dos estrategias para autovalores
cercanos, la rotación plana de `spectral_decomposition` (criterios anisótropos) y la banda de Jacobi de
`eigenprojections` (cinemática finita). Las dos pierden precisión en casos medidos (C = I + 1e-11 en dp, escalas
extremas, excepciones en sp; `ESPECTRAL_F0.md` §1). Mediciones de F0 y su repetición tras D-030/D-031
(`ESPECTRAL_F0.md` §8): todos los candidatos son correctos en la GPU Intel; K es el único dentro de 1,2x en todo
(GPU 1,14x, CPU 0,87–0,92x en los criterios y 0,31–0,50x en la cinemática) y pasa `math_reference`.
**Decisión del usuario:**
- **Algoritmo K:** desviador escalado por potencia de 2 (exacto, `fp_scale`), autovalores en forma cerrada (Kopp
  2008), el vector del autovalor más separado por producto vectorial, el par restante por una rotación plana sin
  desborde (D-028) y los autovalores finales como cocientes de Rayleigh. Errores de 2 a 4 ε en todas las brechas.
- **Nombre:** K es la implementación de `spectral_decomposition` (misma firma; sin genérico nuevo ni envoltorio).
- **Alcance:** los dos consumidores. `eigenprojections` y `eigenvals_refined` se escriben sobre
  `spectral_decomposition` (\( P_a = v_a \otimes v_a \)); se retiran `jacobi_band`, `jacobi_eigen` y
  `JACOBI_GAP_LO/HI_<k>` de `muscle_kinds` (D-018.19a queda reemplazada).
- **F4 (b):** la f de los criterios anisótropos usa los λ de `spectral_decomposition`, la misma fuente que su
  gradiente y hessiana. Desaparece la doble fuente de autovalores, y con ella el problema «marcado, sin corregir» de
  `eigenvals` para los criterios (autorizado por el usuario). `eigenvals` sigue disponible para quien sólo quiera
  valores.
- **F5:** `dEigenvalues_dTensor` y `d2Eigenvalues_dTensor2` se mantienen como API pública (derivadas por
  Cayley-Hamilton, sin vectores), aunque la librería deje de usarlas.
**Fases (en `PLAN_ESPECTRAL.md`):** F1+F3+F4 en un paso (criterios), F2 (cinemática), F6/F7 (limpieza y cierre).
**F2 hecho (2026-11-12):** `eigenprojections` y `eigenvals_refined` sobre `spectral_decomposition`
(\( P_a = v_a \otimes v_a \)); se retiraron `jacobi_band`, `jacobi_eigen`, `JACOBI_GAP_LO/HI_<k>` y la dependencia
de `muscle_math_eigen` sobre `muscle_math_spectral_derivs`. Cambio numérico de la deformación de Hencky
\( \tfrac12\ln\mathbf{C} \) frente a una verdad de 50 dígitos (400 F aleatorias, |F − I| de 1e-1 a 1e-13; script en el
scratchpad): en dp el error relativo baja de 3 a 100 veces (1e-1: 5.3e-13 → 4.5e-15; 1e-6: 1.3e-9 → 3.9e-10) y cerca
de la identidad deja de perderse el desviador (|F − I| ≤ 1e-10: 120 % → 2e-6 … 3e-3, el límite ~ε/|F − I| de formar
C); en sp baja de 2 a 8 veces hasta 1e-6, y por debajo de ~1e-7 (C = I en sp) da H = 0 en lugar de valores
arbitrarios. R cambia ≤ 5e-11 (dp). La tensión y la tangente de las cinemáticas finitas dependen de R y H y no se
midieron aparte; los tests de cinemática y de materiales pasan con sus tolerancias. El salto en los bordes de la
antigua franja desaparece: el test de autoproyecciones (verdad en cuádruple) cubre brechas a ambos lados (2e-2 y
1e-11, 1e-13 en dp) y casi identidad, y falla con la franja; test nuevo `test_near_identity` de la deformación de
Hencky en `kinematics-kin_finite` (falla con la franja en dp).

## D-033 — Skills de Claude Code versionadas en el repo; `check.sh --doc` (2026-11-13)

**Contexto:** la skill `muscle-nuevo-modulo` vivía en un repo aparte y quedó desactualizada con la migración y con
D-030 a D-032; el usuario pidió además skills para revisar algoritmos y documentación. `tools/check.sh` sólo buscaba
FORD en el `PATH` y nunca generaba la documentación donde FORD está en el entorno conda de `environment.yml`.
**Decisión del usuario:**
- Las skills del proyecto se versionan en `.claude/skills/` (`.gitignore`: `.claude/*` y `!.claude/skills/`); el
  resto de `.claude/` (settings, reglas, agentes) y `CLAUDE.md` siguen locales. Un cambio del proyecto que altere una
  regla, una ruta o una decisión que una skill cita actualiza la skill en el mismo PR (`pages/contributing.md`).
- Skills: `muscle-nuevo-modulo` (crear un módulo), `muscle-revisar-algoritmo` (revisar precisión, tests, costo CPU/GPU
  y kernel de un algoritmo) y `muscle-revisar-documentacion` (documentación al día con el código).
- `tools/check.sh` busca FORD en el `PATH`, en el entorno conda `ford` y en `build-check/.ford-venv`; modo nuevo
  `--doc` (lint + FORD + `doc_drift.py`, ~2 min) antes de un PR que toque documentación o API pública.

## D-034 — Matrices con entradas no finitas: `OK_FLAG = .false.` en las inversas y `lu_solve` (2026-11-13)

**Contexto:** el banco de precisión del nivel 0 de la campaña de verificación (`benchmarks/math/bench_linalg.fypp`,
verdad en cuádruple) mostró que las inversas y `lu_solve` son estables hacia atrás (error ≤ 0.45 κ ε, `KAPPA` dentro
del 6 %, sin fallos en escalas 1e±30), pero que una entrada ±Inf daba `OK_FLAG = .true.`: la LU sólo rechazaba un
pivote exactamente nulo o NaN (`abs(p) > 0` es verdadero para Inf). La salida era NaN o finita sin sentido. En un
Newton, un Inf por desborde aguas arriba pasaba como iteración válida.
**Decisión del usuario:** el contrato de `M33INV`…`M99INV`, `LU<n>SOLVE` y `lu_solve` pasa a ser «`OK_FLAG = .false.`,
salida 0 y `KAPPA = huge` si `A` es singular (pivote exactamente nulo) **o tiene alguna entrada NaN/Inf**».
- `lu_factor` (`muscle_math_lu_bodies`) exige un pivote finito además de no nulo: con pivoteo parcial, un Inf en
  cualquier posición llega a un pivote como Inf o NaN (al eliminar contamina las filas de abajo de su columna: Inf,
  Inf − Inf o 0·Inf), así que basta comprobar el pivote: O(n), sin `ieee_arithmetic` (GPU). `lu_solve` con n = 1
  aplica la misma condición. La adjunta de 3x3/4x4 ya rechazaba un determinante o un κ no finitos y cae a la LU.
- No se comprueba que la **salida** sea finita (entrada finita cuya inversa desborda, p. ej. un pivote subnormal):
  no apareció en el banco y costaría n² comparaciones; queda como posible ampliación.
- Tests: ±Inf en cada posición en `test_muscle_math_lu_solve` (n = 1..9) y `test_muscle_math_inverses` (3, 4, 5, 6,
  9), sp y dp; antes del cambio fallaban 714 de 1140 y 320 de 668 comprobaciones. Más un caso de cobertura (lo pasa
  también el código anterior): identidad con ±Inf fuera de la diagonal, multiplicadores exactamente 0 (0·Inf = NaN).

## D-035 — LU desenrollada hasta 7x7 en las inversas y `LU<n>SOLVE` (2026-11-13)

**Contexto:** campaña de verificación, nivel 0 (álgebra lineal pequeña). Se compararon 8 algoritmos de inversa
(`benchmarks/math/bench_linalg.fypp` con `linalg_candidates.fypp`, verdad en cuádruple;
`benchmarks/gpu/bench_linalg_gpu.fypp`): la LU de hoy, Gauss-Jordan, Cholesky, LU sin pivoteo, QR de Householder, inversa por
bloques (inestable, descartada), LU sin ramas y LU con pivoteo **desenrollada** (todo subíndice literal; pivoteo
parcial por compare-and-swap con `merge`, el mismo desempate). En la GPU Intel (sp) la LU de bucles lleva la matriz
a memoria privada (el pivote es un índice de ejecución) y el 6x6 tarda 144 ns; la desenrollada queda en registros
(memoria privada 0) y tarda 23.6 ns (3x3: 5.3 → 3.9; 4x4: 15.8 → 11.8), con la misma precisión (≤ 0.24 κε). La
LU sin pivoteo con bucles también va a memoria privada: lo caro es el índice de ejecución, no el pivoteo.
**Decisión del usuario:**
- `muscle_math_lu_bodies` tiene dos cuerpos: desenrollado para N ≤ `LU_UNROLL_MAX` = 7 (respaldos LU de
  `M33INV`/`M44INV`, `M55INV`, `M66INV`, `LU2SOLVE`…`LU7SOLVE`) y de bucles para N ≥ 8 (`M99INV`, `LU8SOLVE`,
  `LU9SOLVE`, que ningún kernel de modelo usa). El límite acota el código generado (inversas + `lu_solve`: 3.3 mil →
  18 mil líneas; desenrollar todo daba 71 mil) e IGC descarta kernels muy grandes en Release (D-019.8).
- `KAPPA` de `LU<n>SOLVE` (sólo si se pide; ningún kernel lo pide) se calcula con la LU de bucles.
- Mismo contrato (D-034). Efecto medido en los materiales (CPU, un hilo, ABBA): 0.95–0.98 en los que invierten 6x6,
  control 0.98–0.99; en GPU aparecen los kernels sp de `tm_jc_cpb06_ludwik`, que faltaban en Release (D-019.8,
  parcial).
- Otro orden de redondeo: el material frágil `jcfull + vocemod` de `closest_point_time` pasa de 26 a 28 iteraciones
  (resultados iguales a 1e-13); se reemplazan sus 8 registros de referencia que salían de la tolerancia (D-023,
  aprobado), con la nota en la cabecera del archivo.
- Pendiente: Cholesky (más rápido aún para el Newton simétrico definido positivo) y por qué los lotes de Perzyna
  siguen sin kernel en Release.

## D-036 — Alias históricos de tipos en `muscle_tensor_aliases` (rodeo del error interno de ifx en `p%init`) (2026-11-14)

**Contexto:** D-019.4f dejó abierto un error interno de ifx 2026.2 (`#5623`) en 5 tests `tensors-types-*_kinds`.
Se aisló en Windows con reproductores mínimos (ifx 2026.2.0 build 20261001, `-O0` a `-O3`): cualquier `%init(...)`
(arreglo, variable, escalares o palabra clave) sobre un tipo con sufijo (`ten_3D2O_dp`) importado de `muscle_tensors`
falla; con el tipo importado de su módulo de familia, o con el nombre histórico, compila. La causa es que la fachada
importaba cada tipo dp con dos nombres locales (`ten_3D2O_dp` y `ten_3D2O => ten_3D2O_dp`): en un módulo mínimo
basta el renombre en el mismo módulo, aunque ese alias no se exporte (en la fachada sí se exportaban). Con los dos
nombres repartidos en módulos distintos compila. Los reproductores (~5 líneas, contra los módulos de la biblioteca)
no están versionados.
**Decisión del usuario (2026-11-14: «partamos con 2», corregir en `src/` y no sólo en los tests):**
- Nuevo módulo `muscle_tensor_aliases` con los renombres históricos (`ten_3D2O => ten_3D2O_dp`, ..., `iden_2OS => ...`);
  `muscle_tensors` importa sólo los nombres con kind de los módulos de familia y toma los históricos de ese módulo.
  Mismo precedente que `muscle_tensor_minus`.
- Los nombres públicos, los tipos y el orden de almacenamiento no cambian (`same_type_as` entre histórico y `_dp`
  sigue siendo verdadero); sin cambio numérico.
**Verificación (Windows, Debug):** gfortran 16.2 `sp;dp` (la línea base de WSL es gfortran 15.2, 133/133): 132/133
antes y después del cambio, el único fallo es la pila de Windows en `mat_batch_openmp`; con ifx desaparecen los 5
errores internos y los tests ya compilan. Con ifx esos tests siguen
fallando por motivos distintos que el error interno ocultaba: con `/fp:precise` quedan 747 comprobaciones de UDTIO
(salida formateada: registros, lista, matriz, lectura de vuelta) y 2 de `0 .ddot. (-1) = -0` (signo del cero); la
causa de las de UDTIO se aisló después (D-037).

## D-037 — ifx en CPU (Windows): estado de visco sin arreglo de tamaño cero, `/fp:precise`, pila de los tests (2026-11-14)

> **Reemplazada en parte por D-042 (2026-11-18):** la biblioteca ya no lleva `/fp:precise` con ifx en CPU (modelo rápido; con
> `/Qftz-` hasta D-043); los tests sí.

**Contexto:** primera corrida completa de los tests en Windows (ifx 2026.2.0, gfortran 16.2.0 de conda-forge, Debug,
`sp;dp`). Con gfortran pasaban 132/133 y con ifx 102/128. Se atacaron las causas una a una.
**Propuesta aplicada** (a partir de «sigamos para que la librería corra y pasen los tests con ifx»; pendiente de la
aprobación del usuario al revisar el commit):
- **`error #8212` de `VISCO`:** los materiales con 0 ramas de historia (Kelvin) declaraban `h(6, 0)`. ifx no trata como
  inicializado un componente de tamaño cero (ninguna forma de inicializarlo sirve, medido en un módulo mínimo), así que
  rechaza `mat_state_x()` sin argumentos; gfortran lo acepta. Ahora `h(6, max(1, visco_branches))`: con 0 ramas queda
  una columna sin uso (los bucles de `hsv` van de 1 a `visco_branches`). Cambia la forma del tipo de estado de esos
  materiales, no los resultados.
- **Punto flotante:** ifx usa por defecto el modelo rápido (reasociación, contracción) y los tests comparan bit a bit y
  contra formas cerradas. En la rama Windows de ifx, `src/` y `tests/` piden `/fp:precise` salvo en `Profile` (que ya pedía
  `/fp:fast`). Las ramas Linux no se tocaron: no se pudo verificar aquí y cambiarían el host de los tests GPU.
- **Signo del cero:** con `/assume:nominus0` (el valor por defecto de ifx) `SIGN(1.0, -0.0)` da `+1.0`, y el estándar y
  gfortran dan `-1.0`. La suma `a1*b1 + ...` ya daba `-0`: lo que fallaba era el `sign()` de la comprobación
  `0 .ddot. (-1) = -0`. La rama Windows de ifx de `src/` y `tests/` pide `/assume:minus0`, que alinea ifx con el estándar
  y con gfortran. `src/` tiene cinco `sign(1.0, x)`: dos en `math/eigen` y tres en el criterio anisótropo. El resultado
  sólo cambia con un `-0` exacto: `theta = -0` en la rotación de Jacobi (signo de los autovectores) y `lam(i) = -0` en
  `muscle_yield_anisotropic`; el de `1 - d` en `eigen` no puede dar `-0`.
- **Pila:** el hilo principal en Windows tiene 1 MB (8 MB en Linux) y `mat_batch_openmp` necesita ≥ 8 MB (medido con
  `editbin /STACK`). Los tests reservan 16 MB (`/F16777216` con ifx, `-Wl,--stack,16777216` con gfortran).
- **`mat_batch_dev_*` con ifx:** con ifx, `omp_target_alloc`/`memcpy`/`free` sólo funcionan en un programa compilado con
  offload: un build de host los enlaza (`omptarget.lib`) pero el runtime nunca se inicializa y el programa se cae dentro
  de `omptarget.dll`, también con `OMP_TARGET_OFFLOAD=DISABLED`. Sin `MUSCLE_GPU` esos 8 tests no se registran con ifx en
  Windows; corren en el build `MUSCLE_GPU=SPIR64`. Con gfortran se registran como antes (libgomp sirve al host como
  dispositivo). Sólo se midió en Windows: con ifx en Linux se siguen registrando.
**Resultado final (Windows, Debug, con D-038):** gfortran 133/133; ifx 120/120 registrados (los 8 `mat_batch_dev_*` de
arriba no se registran con ifx sin `MUSCLE_GPU`). Antes de D-038 fallaban con ifx los 6 `tensors-types-*_kinds` e
`iden_kinds`, por la salida formateada UDTIO (D-038) y, en los cinco `*_kinds`, por el signo del cero (arriba).
**Tests de compilación fallida con ifx (2026-11-14, después):** los 5 `*_private_params` (`elasticity-linear_private_params`
y `plasticity-yield_criteria-{cpb06,druckerprager,cpb06ex2,yld2004}_private_params`) sólo se registraban con gfortran,
por su texto de error. Ahora también con ifx en Windows, que los reconoce por el número de error de ifx 2026.2
(`#8289` en cuatro, `#6053` en `cpb06`; no por «private», que está en el nombre del archivo) y los hace fallar con `#7002`
(módulo no encontrado) o `catastrophic error`. Medido: pasan con la violación real; fallan con un fuente sin violación y
con un módulo inexistente. Con ifx: 125/125 en CPU (los 8 `mat_batch_dev_*` aún sin registrar; D-039 los hace correr);
gfortran 133/133.

## D-038 — `write(formatted)` ligado a cada tipo; `muscle_tensor_io` sin dependencia de los tipos (2026-11-14)

**Contexto:** con ifx 2026.2, `write(unit, '(DT)') t` no encontraba la rutina de usuario cuando el tipo **y** la interfaz
`write(formatted)` llegaban por un mismo módulo que los reexporta (`muscle_tensors`): escribía como un tipo intrínseco
(`iostat 61`, tipos con componentes) o no escribía nada (`iden_2O`). Se reproduce con una fachada de 4 líneas. Funciona si
el tipo viene de su módulo de familia, si la interfaz se importa directo de `muscle_tensor_io`, y con
`generic :: write(formatted) => proc` ligado al tipo, incluso a través de dos capas de módulos (medido). Afectaba al uso
documentado (`use muscle_tensors` y escribir con `DT`) con ifx.
**Decisión del usuario (2026-11-14: «hagamos la primera, así lo dejamos listo de una vez»):** enlazar la salida formateada
al tipo.
- Cada tipo con salida formateada (los cinco módulos de familia y las identidades, sin y con escala, de cada kind) declara
  `generic, public :: write(formatted) => write_<S>_<k>_tbp` dentro de `#:if defined('ENABLE_UDTIO')`. La envoltura sale de
  la macro común `TENSOR_UDTIO_TBP` (`include/muscle_tensor_common.fypp`); las de las identidades están en su módulo.
- `muscle_tensor_io` ya no usa los módulos de tipos (desaparece el ciclo de módulos con UDTIO que anotaba `muscle_tensor_4o`): sus rutinas
  `print_<d><F>_<k>(vals, unit, iotype, v_list, iostat, iomsg)` y `print_I<X>[S_<k>](...)` reciben las componentes
  almacenadas, son públicas y ya no son la interfaz `write(formatted)`. El texto de la salida y los mensajes de `iomsg`
  (que nombran `print_...`) no cambian.
- `muscle_tensors` ya no importa ni reexporta `write(formatted)`. Cambio de API: `use muscle_tensors, only: write(formatted)`
  deja de compilar; no hay ningún uso así en el repo, y `use muscle_tensors` basta para escribir con `DT`.
- Los tipos con `class(T)` en la envoltura llevan `! lint: allow(oop)` (el estándar exige `class` en UDTIO), como antes la
  rutina; la envoltura es host-only y no la llama ningún kernel.
**Verificación (Windows, Debug):** ifx 120/120 (ver D-037). gfortran 16.2: con `MUSCLE_UDTIO=AUTO` el UDTIO queda apagado
(gfortran < 16.3), así que ese build (133/133) no ejercita los enlaces; con `-DMUSCLE_UDTIO=ON` (`build-gf-udtio`,
`-DENABLE_UDTIO` en el build y ningún test que se salte UDTIO) también pasan 133/133. Los tests de UDTIO no se
modificaron y comprueban el texto de la salida. Con gfortran < 16.3 y OpenMP el UDTIO sigue sin ser thread-safe (el
diseño no lo cambia). Sin verificar: los builds de GPU (`MUSCLE_GPU`) con los tipos que ahora llevan un enlace
`write(formatted)`; Linux.

## D-039 — `mat_batch_dev_*` en CPU con ifx: compilar con offload y ejecutar con el offload desactivado (2026-11-14)

**Contexto:** D-037 dejó de registrar los 8 `mat_batch_dev_*` con ifx en Windows sin `MUSCLE_GPU`, con la hipótesis de que
`omp_target_alloc`/`memcpy`/`free` necesitan un dispositivo. A pregunta del usuario («¿se pueden hacer correr en CPU de alguna
forma?») se midió que no hace falta GPU: el fallo era compilar el programa sin offload.
**Medido (ifx 2026.2.0, Windows):** un programa mínimo que reserva y libera memoria del dispositivo inicial (`omp_get_initial_device()`)
no enlaza sin offload, se cae en `omptarget.dll` si se enlaza con `omptarget.lib`, y funciona (también una región `target`) si se
compila con `-Qiopenmp -Qopenmp-targets:spir64`, con `OMP_TARGET_OFFLOAD=DISABLED` o sin él. El test real
(`mat_batch_dev_cut_vm_bilinear_dp`) compila y enlaza así, con la biblioteca sin `declare target`, y pasa con el offload desactivado.
**Propuesta aplicada (a raíz de esa pregunta; pendiente de la aprobación del usuario al revisar el commit):**
- `muscle_target_test_options` tiene una opción `HOST_OFFLOAD`, que sólo usa el grupo `batch_dev`: con ifx en Windows y sin
  `MUSCLE_GPU` compila y enlaza el test con `-Qopenmp-targets:spir64` y fija `OMP_TARGET_OFFLOAD=DISABLED` en el entorno de
  `ctest`, así que el host es el único dispositivo y la memoria es la del host. Los demás tests `target` no cambian.
- Se retira la exclusión de D-037 (los 8 tests se registran otra vez).
- Un `.exe` ejecutado a mano sin esa variable usaría la GPU de la máquina, si hay una.
**Resultado (Windows, Debug):** ifx 133/133 y gfortran 133/133, con el mismo conjunto de tests en los dos. Sin verificar: ifx
en Linux (la opción sólo se activa en Windows), `MUSCLE_GPU=SPIR64` (no cambia).

## D-040 — Banderas por compilador en `cmake/MuscleCompiler.cmake`; paridad de ifx y ifx en CPU en `check.sh` (2026-11-14)

> **Reemplazada en parte por D-042 (2026-11-18):** con ifx, la biblioteca usa el modelo rápido y las trampas de los 5 tests de
> `math` sólo van en Debug.

**Contexto:** revisión pedida por el usuario («cómo se están separando los casos entre gfortran y ifx; que todos los tests se
puedan correr en ambas plataformas en CPU; que CMake y las banderas queden ordenadas»). Las banderas dependientes del
compilador estaban repartidas en seis archivos (`src/` y `tests/` repetían el mismo esqueleto `ifx-Windows / ifx-Linux /
gfortran`, con los flags de punto flotante duplicados a mano; dos bloques copiados para los tests de compilación fallida;
las trampas de punto flotante y `-O3 -Wall` de los benchmarks sólo con gfortran) y había diferencias de cobertura.
**Medido (Windows: gfortran 16.2, ifx 2026.2; Linux en WSL: gfortran 15.2, ifx 2026.2):**
- el conjunto de tests registrados era el mismo en Windows; en Linux, ifx tenía 128 registrados y fallaban 19 (los 8
  `mat_batch_dev_*` no enlazaban, 6 por el modelo de punto flotante, 5 `*_kinds`): la rama Linux de ifx no tenía los flags de D-037;
- con `/fpe:0` pasan los 5 tests de `math` que en gfortran llevan trampas (los otros fallos de esa prueba eran tests sin trampas
  en gfortran que generan NaN a propósito); con `/check:bounds /check:pointers /check:shape /traceback` ifx pasa 133/133 y
  `ctest` pasa de 12 s a 17 s; `/check:all` deja 5 tests por encima de 300 s sin ningún fallo por diagnóstico; la biblioteca
  con `/warn:all` da 0 avisos;
- `-fno-inline` se ignoraba con ifx en Windows (40 avisos `#10006`; la opción es `/Ob0`) y `/Od` de CMake se anulaba con `/O3` en
  los tests (40 avisos `#10120`).
**Decisión del usuario («reordenar más paridad, pero en Linux si está ifx que también compile y pruebe con él»):**
- Nuevo `cmake/MuscleCompiler.cmake`: la única tabla de banderas por compilador y sistema (`MUSCLE_OPT_LIBRARY`,
  `MUSCLE_OPT_TESTS`, `MUSCLE_FLAG_NO_INLINE`, `MUSCLE_FLAGS_HOST_OFFLOAD`, ...) y las funciones `muscle_fpe_traps` y
  `muscle_add_compile_fail_test`. `src/`, `tests/` y `benchmarks/` la leen; sólo quedan consultas al compilador en
  `cmake/MuscleGpu.cmake` y en dos comprobaciones de `src/` (versión de gfortran para UDTIO, sonda de auditoría). Se quita el
  código comentado y el `FVERSION` huérfano del `CMakeLists.txt` raíz.
- Paridad de ifx: trampas en los 5 tests de `math` (`/fpe:0`, `-fpe0`); en la biblioteca en Debug, `/warn:all` y comprobaciones de
  límites, punteros y forma con `/traceback` (el equivalente de `-Wall -fcheck=all -fbacktrace` de gfortran); `/Ob0`; el modelo
  preciso y el signo del cero (D-037) también en Linux; los tests de compilación fallida y `mat_batch_dev_*` (D-039) también en Linux.
- Un build con GPU (`MUSCLE_GPU` distinto de `OFF`) conserva los flags de ifx de antes: ni el modelo preciso, ni el signo del cero,
  ni los diagnósticos de Debug, porque se midieron sólo en CPU y los tests de un build GPU comparan bit a bit el dispositivo con
  el host. Medido: configurado con `-DMUSCLE_GPU=SPIR64` en Linux, el árbol nuevo y el commit anterior difieren en 5 de 269
  comandos (los `-fpe0` de los tests de `math`, que ese build no compila: sólo construye `muscle` y `build_target_tests`).
- `tools/check.sh`: etapa nueva de ifx en CPU (`BUILD_DIR-ifx`), en la compuerta completa y con `--quick` sólo con `--ifx`; si no hay
  ifx se salta con un mensaje. Muestra los avisos de ifx y no los cuenta.
**Trampas encontradas:**
- `target_compile_options` elimina las opciones repetidas: `-check bounds -check pointers -check shape` pasaba a `-check bounds
  pointers shape` e ifx tomaba `pointers` y `shape` por archivos. Con una sola opción, `-check bounds,pointers,shape`. (En Windows
  las opciones son distintas, `/check:bounds`, y no ocurre.)
- Los logs incrementales de ifx ocultaban 42 avisos `#8889` que sólo salen en un build completo.
**Verificación:** gfortran en Windows: los 1046 comandos de compilación y enlace de `ninja` son idénticos, en el mismo orden, a los
del commit anterior (árbol de trabajo temporal), con los mismos 133 tests. Resultados: Windows gfortran 133/133, ifx 133/133;
Linux gfortran 133/133, ifx 133/133; `tools/check.sh --quick --ifx` en Linux OK. Los comandos de ifx cambian a propósito (comprobado en
`compile_commands.json`: 143/143 comandos de la biblioteca con `/check:bounds`, `/warn:all`, `/traceback`; ningún test con `/Od`;
66/66 tests `target` con `/Ob0`; 8/8 `batch_dev` con `spir64`; 5 tests con `/fpe:0`).
**Sin verificar:** la compuerta completa de `check.sh` (compilar y correr los builds de GPU: sólo se configuró `SPIR64` y se
compararon los comandos); los flags nuevos de ifx (modelo preciso, signo del cero, diagnósticos) en un build de GPU; `-fpe0` de ifx aplana los
denormales según la documentación de Intel (no medido: sólo se usa en 5 tests, que pasan).
**Pendiente:** (hecho el 2026-11-19: procedimientos internos del programa) 42 avisos `#8889` de ifx en 5 tests antiguos (`fd_known_functions`, `math_inverses`, `os_chaboche`, `visco_kelvin`,
`visco_maxwell`) que definen subrutinas externas tras `end program`: moverlas a un `contains` o a un módulo.

## D-041 — Modelo rápido de ifx en la biblioteca: evaluado y aplazado; iteraciones del Newton acotadas por caso (2026-11-18)

> **Reemplazada en parte por D-042 (2026-11-18):** el modelo rápido se adoptó sin esperar a mejorar el Newton, con JC+Voce como
> caso sensible; el criterio de iteraciones sigue.

**Contexto:** el usuario pidió quitar `/fp:precise` de ifx (D-037) y, si hacía falta, que los tests dejaran de comparar bit a bit.
Se midió en un árbol aparte (ifx 2026.2.0, Windows y Linux en WSL, `sp;dp`).
**Medido, modelo rápido en la biblioteca:**
- Debug (biblioteca a `-O0`): con los tests en `/fp:precise` y la biblioteca rápida con `/Qftz-`, 133/133 en los dos sistemas. No es
  representativo: a `-O0` el modelo rápido casi no transforma nada (hallazgo del reviewer).
- `Release` (biblioteca optimizada): fallan 9 tests en Linux y 10 en Windows, con las mismas comprobaciones: `a/s` (≤ 1 ulp), `.ddot.`
  2D/3D (hasta 16 ulp en sp), `NORM_INF` frente a `maxval(sum(abs(A), dim=2))` bit a bit (sp), `Yld2004` conjunto frente a funciones
  (0.3 ulp), `perzyna_checks` en sp (1.98e-9 sobre `TOL_FLOW_sp = 1e-9`), la referencia de `closest_point_time` en JC completo + Voce
  modificado (iteraciones 7–33 frente a 23–53; valores dentro de 1.7e-9; la tangente por diferencias finitas sobre el Newton difiere en
  ~5e2 porque amplifica el ruido de la convergencia) y, sólo en Windows, una operación inválida atrapada en `math_spectral_kinds`.
- Aislamiento de componentes (Windows, `Release`, biblioteca rápida más una opción): `/Qfp-speculation:safe` sola arregla los 10 tests;
  división y raíz exactas dejan 3; trascendentes exactas o sin FMA, ninguno. Pero con especulación segura la biblioteca es 19–34 %
  más lenta que con `/fp:precise` (Linux): ifx desactiva entonces casi todas las optimizaciones de punto flotante.
- Velocidad (`Release`, un hilo fijado a un núcleo, mínimo de 7 rondas ABBA, mismos resultados físicos): modelo rápido / preciso en
  Windows 0.973–1.010 (dentro del ruido); en Linux 0.978–0.995 en el return mapping (`bench_closest_point_scalability`, 20 000
  puntos) y 0.934–0.996 en la cinemática finita (`bench_kin_kernel`, 4–7 % más rápido en 5 de 6 casos).
- Otros hallazgos: sin `/Qftz-` el modelo rápido aplana los subnormales y la biblioteca cambia de rama (`JCfull` con
  `0 < epd < tiny`); compilado con el modelo rápido, un test reduce a `falso` una comparación con `+Inf` (el compilador supone que no
  hay infinitos; ifx no acepta `-fhonor-infinities` ni `-fno-finite-math-only`); con las banderas rápidas ifx se cayó dos veces de forma
  intermitente (PROBLEMAS).
**Iteraciones del Newton (todos los casos de los 5 tests de secuencia del solver, gfortran Debug e ifx rápido Release, sp y dp):** de 69
casos, 66 tienen pasos plásticos que convergen (3 no tienen ninguno): 51 convergen en ≤ 12 iteraciones y 15 necesitan 15–53, también con gfortran (CPB06, CPB06ex2 y Yld2004 en `closest_point`, 4 casos de
`closest_point_2`, per3+Ludwik y Chaboche3 en Perzyna, JC+Voce, RK, NNL y VA en `time`). Algunos casos no convergen a propósito en
ciertos pasos. Con el modelo rápido, JC+Voce en sp deja de converger en el paso 7 (gfortran: 18 iteraciones); ese caso tiene
`check_sp=.false.`, así que hoy ningún test lo vería.
**Decisión del usuario (2026-11-18):**
- La biblioteca **conserva `/fp:precise`** (D-037, D-040 sin cambios) hasta mejorar el Newton de los casos lentos (tarea siguiente,
  empezando por JC+Voce); entonces se vuelve a medir el modelo rápido. Quedan aprobadas para ese momento, y no aplicadas: `a/s` 2 ulp,
  `.ddot.` 32 ulp, `NORM_INF` 8 ulp (a medir), `Yld2004` 2 ulp, `TOL_FLOW_sp` 1e-8, y en las 5 pruebas de `math` con ifx trampas sólo en
  Debug con especulación segura (sin trampas optimizado).
- **Criterio de iteraciones (aplicado):** cada caso de los tests de secuencia del solver lleva `iters_max` (por defecto 20 = 1.5 × 12, el
  máximo de los casos rápidos: un Newton con convergencia cuadrática converge en pocas iteraciones); los 15 casos lentos llevan su tope, 1.5 veces el máximo medido redondeado a
  múltiplo de 5 (60–80 en `closest_point`, 25–30 en `closest_point_2`, 40 en Perzyna, 30–80 en `time`). Todo paso que converge debe
  quedar dentro, en sp y dp. La referencia ya no compara el número de iteraciones (era ±1): sigue exigiendo el estado exacto
  (`reference_check` con `status_iters`; en modo estricto, `MUSCLE_REFERENCE_STRICT=1`, todo sigue bit a bit). Un fallo del tope
  imprime las iteraciones y el tope. Un caso nuevo que necesite más de 20 indica un Newton lento (`pages/contributing.md`).
  Con `/fp:precise` la comparación ±1 no fallaba en ninguna configuración medida: su retirada es preventiva, para el modelo rápido y
  otros compiladores (en JC+Voce pasa de ±1 a ≤ 80 con 23–53 medidas).
**Verificación:** 133/133 en Windows (gfortran e ifx, Debug) y en Linux (gfortran e ifx, Debug y `Release`). Mutaciones del área `solvers`
(`--samples all`, 200; medido con el tope común de 15, y subirlo no puede perder detecciones porque sin topes, en `HEAD`, el resultado
era el mismo): resultado idéntico mutación por mutación al de `HEAD` (80 detectadas por la referencia, 55 sólo por los
unitarios, 42 por ninguno, 23 no compilan): ninguna que la comparación ±1 detectaba quedó sin detectar; las 13 que sólo detecta la
referencia (camino del Newton) siguen detectadas.
**Pendiente:** mejorar el Newton de los casos lentos (JC+Voce primero; revisar su `check_sp=.false.`); `.claude/rules/testing.md` dice
aún «iteraciones ±1» (archivo local del usuario).

## D-042 — Modelo rápido de ifx en la biblioteca; tolerancias en ulp y JC+Voce como caso sensible (2026-11-18)

> **Reemplazada en parte por D-043 (2026-11-19):** JC completo tiene el piso de tasa de JC; el caso sensible, su mecanismo
> (`sensitive`, `FAST_FP`, `TOL_SENSITIVE_FAST`, el define `MUSCLE_FAST_FP`) y `/Qftz-` (`-no-ftz`) se retiraron.

**Contexto:** D-041 aplazó el modelo rápido hasta mejorar el Newton de los casos lentos. Antes de eso el usuario pidió revisar si
JC completo + Voce modificado (`tm_jcfull_vm_vocemod`, caso 3 de `closest_point_time`), el único caso cuya referencia fallaba con
el modelo rápido, es un caso especial que se mueve con cualquier cambio mínimo.
**Medido (estudio de sensibilidad, gfortran e ifx con `/fp:precise`, Debug y `Release`):** con perturbaciones relativas de ±1e-5 a
±1e-15 de la deformación de la secuencia (`a_y`), el camino del Newton cambia también con el modelo preciso: en dp los pasos 5 y 7 dejan de converger con
δ = −1e-11 en las cuatro configuraciones precisas, y los pasos 1 y 6 no convergen en ninguna. El caso es frágil en sí mismo (lo que
cambia es el camino del Newton, que no tiene verdad independiente); no es un defecto del modelo rápido.
**Decisión del usuario (2026-11-18: «el primero de quitarla, caso aparte y dejar documentado para corregir a futuro que es un caso
sensible»):**
- **Biblioteca con ifx (CPU, Windows y Linux):** sin `/fp:precise` (modelo rápido por defecto), con `/assume:minus0` (D-037), `/Qftz-`
  (`-no-ftz`: el modelo rápido aplana los subnormales y la biblioteca cambiaba de rama, D-041) salvo en `Profile`, y en Debug
  `/Qfp-speculation:safe` (`-fp-speculation=safe`). Los tests siguen con `/fp:precise` (sus formas cerradas y comparaciones exactas
  suponen la semántica del estándar). `Profile` no cambia (`/fp:fast`). El build GPU no cambia. Reemplaza en parte a D-037 y D-040.
- **Trampas de punto flotante de ifx (`/fpe:0`, `-fpe0`, los 5 tests de `math`):** sólo en Debug, donde la biblioteca lleva
  especulación segura; optimizado, el modelo rápido evalúa por especulación operaciones cuyo resultado no se usa (una operación
  inválida atrapada en `math_spectral_kinds`, D-041). gfortran conserva sus trampas en todas las configuraciones.
- **Define de fypp `MUSCLE_FAST_FP`** cuando la biblioteca usa el modelo rápido (ifx sin GPU, `cmake/MuscleCompiler.cmake`); los
  tests lo leen como `FAST_FP`.
- **Tolerancias aprobadas en D-041, aplicadas:** `a/s` de los cinco `tensors-types-*_kinds`, 2 ulp; `.ddot.` 2D frente a 3D embebido
  (`2o_kinds`), 32 ulp (16.4 medidos en sp); `NORM_INF` frente a `maxval(sum(abs(A), dim=2))`, 8 ulp; `Yld2004` conjunto, conjunto
  específico y `point2` frente a las funciones, 2 ulp; `TOL_FLOW_sp` de `perzyna_checks`, 1e-8 (1.98e-9 medido). La de `.ddot.` usa como escala
  la suma de |a_ij b_ij| (`check_scaled`), no el valor: con las matrices de escala 1e-3 del test, una tolerancia relativa con piso 1
  no comprobaría nada (hallazgo del reviewer). `.ddot.` 2D/3D y Yld2004 conjunto/`point2` comparan dos caminos de la biblioteca con
  otra agrupación de las operaciones; las demás comprobaciones de dos caminos del mismo binario (lote = punto, genérico = específico,
  `pack`/`unpack`, Yld2004 sin `ddf`) siguen bit a bit.
- **JC+Voce, caso sensible conocido** (`solver_case%sensitive`): con `FAST_FP`, sus resultados de referencia se comparan con 2e-9
  (`TOL_SENSITIVE_FAST`; 1.7e-9 medido en Linux y 1.45e-9 en Windows, frente a 1e-9 de la categoría) y no se comparan su tangente
  numérica de referencia (diferencias finitas sobre el Newton: 4e-9 en el primer paso y 5.6e2 en el paso 7) ni la comprobación de su
  tangente analítica por diferencias finitas. Su tangente analítica de referencia sigue a 1e-9 (3.8e-10 medido). El estado sigue
  exacto, el tope de iteraciones (80) sigue y su sp ya no se comprobaba (`check_sp=.false.`). Con gfortran o con el modelo preciso no
  cambia nada. **A corregir a futuro**, al mejorar su Newton (PROBLEMAS).
**Verificación:** 133/133 en Windows (gfortran 16.2 e ifx 2026.2, Debug y `Release`) y en Linux (WSL: `tools/check.sh --quick --ifx`,
gfortran 15.2 e ifx en Debug, y los dos en `Release`). El define llega sólo a los builds de ifx (`FAST_FP = .true.` en el código generado
de ifx, `.false.` en el de gfortran). Con ifx `Release` en Windows, JC+Voce queda en 1.45e-9 en resultados, 3.8e-10 en la tangente
analítica y 4e-9 / 5.6e2 en la tangente numérica (`MUSCLE_REFERENCE_REPORT=1`): sin el caso sensible su test fallaría. Mutaciones
(`--samples all`, gfortran, árbol nuevo frente a `HEAD`): `types` 180, `linalg` 543, `solvers` 200 y `yield` 1310, idénticas mutación
por mutación (`solvers` mantiene sus 13 que sólo detecta la referencia, como en `HEAD`). Revisión del reviewer aplicada.
**Pendiente:** quitar `sensitive` de JC+Voce al mejorar su Newton (hecho en D-043); los 272 avisos `#10120` de ifx en los tests `Release` (corregido en D-044) (CMake pone
`/O2` y los tests `/O3`; anteriores a esta decisión); la etapa ifx de `check.sh` sólo compila Debug, donde el modelo rápido casi no
transforma nada: el riesgo del modelo rápido sólo se ve en `Release` (correrlo a mano en las pruebas finales).

**Enmienda (2026-12-01, decisión del usuario; D-057):** «lote = punto», «genérico = específico» (los dos caminos
del kernel en `mat_smoke` y `mat_init`) e «Yld2004 sin `ddf`» dejan de ser bit a bit y pasan a unos pocos ulp, como las
demás comprobaciones de dos caminos: con ifx `-ipo` (`Profile`) la biblioteca con su modelo rápido se especializa en cada
llamada y redondea hasta 18 ulp distinto (`FEW_EPS = 32`, con la escala de cada componente de la historia en el lote), y
Yld2004 sin `ddf` ya difería en 1 ulp con gfortran `Release`. También a 2–4 ulp: Hill48 conjunto y «point» frente a las
funciones, la norma 2D frente a 3D y `FD_*(scale)` (FMA de nvfortran y banderas rápidas). Siguen exactos: estado,
iteraciones, `pack`/`unpack`, las posiciones de la tabla de `mat_init` y `KAPPA == COND_INF` (el mismo producto).

## D-043 — Piso de tasa `epmin` en JC completo; la biblioteca de ifx sin `/Qftz-` (2026-11-19)

**Contexto:** el usuario quiso que la biblioteca funcionara con el modelo rápido de ifx sin `/Qftz-`, también optimizada, y
cuestionó que una rama dependiera de los subnormales. Esa rama era la de JC completo (`muscle_vp_jcfull`): flujo 0 con
\( \dot\epsilon_p \le 0 \) (fallo heredado, D-017.7), piso en `tiny` del logaritmo y derivada respecto de la tasa 0 bajo `tiny` y
\( \sigma_y C/\dot\epsilon_p \) encima. Con los parámetros del caso de prueba (C = 0.014, \( \dot\epsilon_{p0} = 1 \)) el factor
\( 1 + C\ln\dot\epsilon_p \) es negativo para \( \dot\epsilon_p < e^{-1/C} \approx 10^{-31} \) (≈ −8.9 en `tiny`): flujo negativo, un salto
a 0 en la tasa nula y una derivada ≈ 1e306. Al aplanar un subnormal a 0, el modelo rápido sólo cambiaba de un lado del salto al otro.
**Decisión del usuario (2026-11-19, «piso epmin como JC»):** JC completo usa el piso de tasa de JC (`muscle_vp_jc`):
- parámetro nuevo `epmin` (\( \dot\epsilon_{min} \), 1e-7 por defecto), **al final** del tipo y de `MODEL_PARAMS`; bajo el piso
  \( x = \dot\epsilon_{min}/\dot\epsilon_{p0} \) (flujo constante, positivo y continuo, derivada respecto de la tasa 0), también con tasa nula o
  negativa;
- `vp_newton_dstress_dep_jcfull_<k>` (`VISCOPLASTIC_FLOOR`): la dirección del Newton usa la derivada por la derecha en el piso, como JC
  (D-018.19b); la ley y la tangente conservan el 0;
- `MODEL_DOMAINS`: `mat_init` exige \( C\,|\ln(\dot\epsilon_{min}/\dot\epsilon_{p0})| < 1 \), como JC.
- **Cambio de API:** el arreglo `props` de un material con JC completo tiene un valor más (`epmin`, tras `T_current`): se corren los
  parámetros que le siguen (en `tm_jcfull_vm_vocemod`, `epmin` es `props(9)` y la ley de endurecimiento empieza en `props(10)`).
- La biblioteca de ifx deja `/Qftz-` (`-no-ftz`): ninguna rama depende ya de los subnormales.
- Se retira el caso sensible de D-042 y todo su mecanismo (ningún caso lo usa); JC+Voce vuelve a comprobar sp (`check_sp`), con el tope
  por defecto (20) y la comprobación de su tangente por diferencias finitas.
**Medido (caso 3 de `closest_point_time`, gfortran):** iteraciones por paso 6–8 (antes 22–53, y los pasos 1 y 6 no convergían en 200);
los pasos 1 y 6 (una carga bajo fluencia y una descarga) son ahora elásticos. Referencia regenerada con
`tests/reference/solvers/regenerate.sh` (Linux, gfortran 15.2, Debug): 23 registros del caso 3 cambian (8 `result`, 6 `tangent`,
9 `tangent_num`) y se quitan 2 (las tangentes de los pasos 1 y 6); en los pasos plásticos que convergen, ≤ 3.3e-12 relativo en
`result`, ≤ 5.8e-10 en `tangent` y ≤ 4e-9 en `tangent_num` (antes 2.8e305 en los pasos 0, 1 y 6); ningún registro de otro caso ni de
Perzyna cambia.
**Tests nuevos (antes de implementar):** `vp_laws_kinds` (forma cerrada con el piso, valor por defecto de `epmin`), `vp_laws_limits`
(`test_jcfull_newton`: en el piso y con tasas nula y negativa, flujo positivo, derivada del Newton contra forma cerrada y contra
diferencias finitas laterales, continuidad en el piso, y por encima del piso igual a `dstress_dep`), `material_init` (`vp epmin` en el
contrato y la condición de dominio en Fortran, como JC),
`test_muscle_material_props.py` (la condición de dominio), `material_smoke` (JC completo ya tiene dominio elástico).
**Recorte del multiplicador:** el caso 3 viejo era el único que pasaba por el recorte \( \Delta\lambda \ge 0 \) del Newton de
`closest_point_time` (`muscle_closest_point_time_body.fypp`, con la reducción de `omega` que le sigue); con el piso ya no, y 3 mutaciones de
esas líneas dejaron de detectarse. Para encontrar otro, se agregaron en una copia 112 variantes de los casos del test (pasos de tiempo
×1e-4 a ×1e4, deformación ×1 y ×3) y se compararon los resultados con el recorte mutado: lo usan 7 variantes de RK y NNL. Se agrega el
caso NNL con `dt = 1` (número de caso 0, sin referencia nueva): converge en todos sus pasos (≤ 17 iteraciones; el paso 2, un incremento
plástico de 6e-8, pasa por el recorte). Campo nuevo `solver_case%converges`: todos los pasos deben converger (dp, y sp con `check_sp`),
porque cambiar la reducción de `omega` hace que los pasos siguientes dejen de converger, cosa que el test no comprobaba. Las 3 mutaciones
vuelven a detectarse.
**Verificación:** 133/133 en Windows (gfortran 16.2 e ifx 2026.2, Debug y `Release`) y en Linux (WSL: `tools/check.sh --quick --ifx`, con el
lint, gfortran 15.2 e ifx en Debug, y los dos en `Release`); la biblioteca de ifx `Release` compila con `/O2` y el modelo rápido, sin
`/Qftz-`. Referencia en modo estricto (`MUSCLE_REFERENCE_STRICT=1`, Linux gfortran Debug): pasa. Mutaciones (`--samples all`, gfortran):
`vp` 408, ninguna detección perdida (en `muscle_vp_jcfull` sobrevive 1, `denomT > 0 → > 1`, frente a 4 en `HEAD`; fuera de ese archivo los
mismos 16 supervivientes); `solvers` 200, las 3 del recorte detectadas otra vez (por el test de secuencia de `closest_point_time`, grupo
`reference`). El cuelgue intermitente de `gpu-family_target_hard_*` con gfortran en Windows se repite igual en `HEAD` (2 de 30), no es de
este cambio (PROBLEMAS). Revisión del reviewer aplicada (el dominio en Fortran, `newton_dstress_dep` con las mismas operaciones que
`dstress_dep` fuera del piso, referencia regenerada otra vez: sólo cambian bits del caso 3, notas de D-037, de `solvers.toml` y de la GPU).
**Pendiente:** medir otra vez `tm_jcfull_vm_vocemod` en la GPU (su `f0 = 2` de `tests/gpu/target_cases.py` y su exclusión en sp de
`tools/gpu_skip_tests.sh` se midieron antes de este cambio, ESTADO_OPTIMO).

## D-044 — `Release` a `-O3` en todos los compiladores; los tests sin el nivel de optimización de CMake (2026-11-19)

**Contexto:** con ifx en Windows los tests de `Release` daban 272 avisos `#10120` («overriding '/O2' with '/O3'»): CMake pone `/O2` en
`CMAKE_Fortran_FLAGS_RELEASE` y los tests piden `/O3` en toda configuración (el mismo caso que el `/Od` de Debug, D-040). Además la
biblioteca de ifx en Windows quedaba en `/O2`, y en Linux (ifx y gfortran) y con gfortran en Windows en `-O3`.
**Decisión del usuario (2026-11-19: «dejar por defecto O3 en release en todos»):**
- `tests/CMakeLists.txt` quita el nivel de optimización de las banderas de CMake de cada configuración (`/Od`, `/O1`, `/O2`, `-O2`,
  `-O3`, `-Os` en Debug, `Release`, `RelWithDebInfo` y `MinSizeRel`); quedan las demás (`/DNDEBUG`, información de depuración). Los
  tests siguen en `-O3` en toda configuración. Antes sólo se quitaba `/Od`.
- `cmake/MuscleCompiler.cmake`: con ifx en Windows, `Release` usa `/O3` en lugar de `/O2` (también la biblioteca y un build con GPU).
  Se cambia la variable en el ámbito del proyecto, no la caché (que sigue mostrando `/O2`).
**Verificación:** Windows: ifx Debug y `Release` (ya con `/O3`, biblioteca y tests), gfortran Debug y `Release`: 133/133 (un `Debug` de
gfortran tuvo el cuelgue intermitente conocido de `gpu-family_target_hard_sp`, PROBLEMAS); los avisos de ifx quedan en los 42 `#8889`
conocidos. Linux (WSL): `tools/check.sh --quick --ifx` y `Release` con gfortran e ifx, 133/133, 0 avisos de ifx en `Release` (allí no
cambia nada: CMake ya ponía `-O3`). Sin medir: la velocidad de la biblioteca de ifx en Windows con `/O3` frente a `/O2`.

## D-045 — Un entorno conda (`muscle`) con todo lo del build y `CMakePresets.json`; el archivador de gfortran sin `-DCMAKE_AR` (2026-11-19)

**Contexto:** compilar en Windows pedía tres cosas separadas que el usuario tenía que juntar a mano: fypp y FORD en el
entorno conda `ford` (el único que creaba `environment.yml`), gfortran y BLAS/LAPACK en otro entorno (`gfortran`) y, con
gfortran, `-DCMAKE_AR`/`-DCMAKE_RANLIB` apuntando a `x86_64-w64-mingw32-{ar,ranlib}` (el gfortran de conda-forge no trae un
`ar` a secas: CMake dejaba `CMAKE_AR` sin encontrar y la biblioteca estática no enlazaba). VS Code (CMake Tools) sin presets
configuraba con lo que hubiera en el `PATH` (ifx sin `setvars`, `cl` de Visual Studio, sin fypp) y fallaba. Es el punto M6 de
`ANALISIS_MANTENIBILIDAD.md` («entorno no fijado: ningún compilador»).

**Decisión:**
- `environment.yml` crea **un** entorno, `muscle` (antes `ford`), sólo de conda-forge (`nodefaults`): Python 3.10, CMake ≥ 3.25,
  Ninja, gfortran, OpenBLAS (`libblas`/`liblapack` en su variante openblas: la de MKL, la por defecto en Windows, pesa
  varios GB), graphviz, y por pip FORD, fypp ≥ 3.1 y fortls. ifx sigue viniendo de oneAPI, fuera del entorno.
- `CMakePresets.json` (esquema 6, CMake ≥ 3.25): `gfortran-debug`, `gfortran-release`, `ifx-debug`, `ifx-release`, cada uno en
  `build/<preset>`, Ninja; C con `gcc` o `icx` (también en Windows: antes el C de ifx era `cl`); el preset de build compila
  `all` y `build_all_tests`, el de test muestra la salida de los que fallan. Los presets no ponen rutas: usan las
  herramientas del `PATH` (el entorno activo, o `cmake.environment` en el `.vscode/settings.json` local; README, *Building*).
  Los de ifx necesitan oneAPI cargado antes (CMake Tools no corre `setvars` en modo presets).
- `cmake/MuscleCompiler.cmake`: con gfortran, si `CMAKE_AR` no se encontró se toma `CMAKE_Fortran_COMPILER_AR` (el `gcc-ar`
  junto al compilador, que CMake sí encuentra) y lo mismo con `ranlib`.
- `tools/check.sh` y `ford_build.sh` buscan FORD en el entorno `muscle` y, si no, en `ford` (instalaciones previas).

**Consecuencias:** en Linux y en Windows basta `conda env create -f environment.yml`, `conda activate muscle` y
`cmake --preset gfortran-debug` (o elegir el preset en VS Code). Un Miniconda que aún lista el canal `defaults` pide antes
aceptar sus términos de servicio (`conda tos accept`) o quitarlo; Miniforge no. El directorio `build/` pasa a contener un
subdirectorio por preset.
**Verificación:** Windows: `gfortran-debug` con gfortran, gcc, OpenBLAS y fypp sólo en el `PATH` (sin `-DCMAKE_AR`): 133/133;
`ifx-debug` (oneAPI cargado, `icx`): 133/133. Linux (WSL, herramientas del sistema): `gfortran-debug` e `ifx-release`: 133/133.
`environment.yml` resuelto en seco en Windows (gfortran 16.2, OpenBLAS 0.3.34, sin MKL); el entorno `muscle` aún no se creó ni
se probó en una máquina nueva.

## D-046 — Paquete CMake instalable: `find_package(muscle)` sin rutas a mano y OpenMP en la interfaz del target (2026-11-20)

**Contexto:** al escribir el tutorial del README se probó instalar MUSCLE (`cmake --install`) y usarlo desde un proyecto aparte
con el ejemplo del README. Fallaba de dos maneras: `muscle-config.cmake` se instalaba en `<prefix>/lib/`, donde
`find_package` no busca (había que pasar `-Dmuscle_DIR=<prefix>/lib`), y el enlace del programa fallaba con
`undefined reference to omp_get_num_threads`: la biblioteca se compila con OpenMP (`MUSCLE_OPT_LIBRARY`) pero el target no
pasaba esa dependencia a quien lo usa (los tests y los benchmarks la agregaban por su cuenta).

**Decisión:**
- `src/CMakeLists.txt`: `target_link_libraries(muscle INTERFACE OpenMP::OpenMP_Fortran)` (INTERFACE: no cambia cómo se compila
  la biblioteca, sólo lo que recibe quien la enlaza).
- El paquete se instala en `<prefix>/lib/cmake/muscle/` (`muscle-config.cmake`, `muscle-config-version.cmake` con la versión del
  proyecto y compatibilidad `SameMinorVersion`, `muscle-targets*.cmake`); la biblioteca sigue en `lib/` y los módulos en
  `include/`. `muscle-config.cmake` hace `find_dependency(OpenMP COMPONENTS Fortran)` antes de importar el target.
- Uso: `find_package(muscle REQUIRED)` con `CMAKE_PREFIX_PATH=<prefix>` y `target_link_libraries(<app> PRIVATE muscle)`. Los
  módulos `.mod` son del compilador que construyó MUSCLE: el programa se compila con el mismo. BLAS/LAPACK quedan con las rutas
  absolutas de la máquina que construyó (el paquete no es reubicable entre máquinas).

**Consecuencias:** el README tiene un tutorial de punta a punta (herramientas, entorno, presets, VS Code, materiales propios,
instalación y un proyecto que usa la biblioteca). En Windows, `ifx` necesita además `icx` (otro instalador de Intel: el de
Fortran no lo trae), las herramientas C++ de Visual Studio y oneMKL (el OpenBLAS de conda exporta `sgemm_` y `ifx` en Windows
llama `SGEMM`: CMake no encuentra BLAS); VS Code abierto desde el menú de inicio no ve ni oneAPI ni el
entorno conda, así que `tools/vscode.cmd` carga oneAPI (si está) y después el entorno `muscle` (su CMake antes que el de Visual
Studio) y abre VS Code; `--check` lista lo que encuentra. `.gitattributes` fija CRLF para `*.cmd`/`*.bat`.
`tools/install_windows.ps1` instala con `winget` lo que falta (Miniforge, el entorno, y con `-VSCode`/`-Ifx` VS Code, Build Tools
con C++, Intel Fortran y oneMKL); `icx` no está en `winget` y queda como paso manual (decisión del usuario: mantener `icx` como C
de los presets `ifx-*` en vez de `cl`, aunque `ifx` + `cl` pasa 133/133 en Windows). Probado aquí con `-DryRun` (con todo instalado
y simulando una máquina sin Visual Studio ni oneAPI) y, de verdad, por el usuario en una máquina Windows limpia (Hyper-V): el
script corre completo y, con `tools/vscode.cmd`, VS Code configura el preset `ifx-release`. Detalles de Windows que salieron
en esa prueba: Windows PowerShell 5.1 convierte en error la salida por stderr de un programa redirigido (el script los corre con
`Invoke-Quiet` y decide por el código de salida); la ruta `Program Files (x86)` rompe un bloque `( )` de cmd (`tools/vscode.cmd`
no usa bloques con la ruta de Visual Studio).
Quien usaba `-Dmuscle_DIR=<prefix>/lib` debe pasar a `CMAKE_PREFIX_PATH=<prefix>` (o
`-Dmuscle_DIR=<prefix>/lib/cmake/muscle`).
**Verificación:** `gfortran-release` e `ifx-release` en Windows y en Linux (WSL): 133/133, `cmake --install` y un proyecto aparte
con el ejemplo del README (`find_package(muscle)`, sin `find_package(OpenMP)` propio) compila, enlaza y da `sigma_xx = 848.8317…`
en 4 iteraciones. Lint OK. Con el orden de `tools/vscode.cmd` (oneAPI y después el entorno conda): `ifx-debug` y
`gfortran-debug` en Windows 133/133 (ifx toma `link`/`lib` de Visual Studio; gfortran, `gcc-ar` del entorno).

## D-047 — Build sin dp (`-DMUSCLE_REAL_KINDS=sp`) para GPU sin FP64; los nombres históricos dp sólo existen con dp (2026-11-21)

**Contexto:** la GPU de pruebas (Intel UHD 770) no tiene FP64. En Linux su driver lo emula (`OverrideDefaultFP64Settings=1`,
`IGC_EnableDPEmulation=1`); el driver de Windows no (32.0.101.5972 y 32.0.101.7092: ni esas variables, ni
`NEO_FP64_EMULATION`, ni claves de registro, PROBLEMAS). Una imagen de dispositivo con cualquier operación dp no carga, y cada
módulo de material trae sus kernels por lotes sp y dp: en Windows no corría en la GPU ningún test de materiales, tampoco los sp
(tensores y familias sí: su código dp sólo entra a la imagen si un kernel lo usa). Lo mismo pasa con cualquier GPU sin FP64.
Hasta ahora `MUSCLE_REAL_KINDS` exigía dp porque los nombres históricos (`ten_3D2Osym`, `iden_2OS`, ...) son alias de los tipos dp
(D-003).
**Decisión del usuario (2026-11-21, opción 3 de tres: frente a sólo validar tensores y familias en Windows, o separar los kinds
de GPU de los de CPU):** se permite un build sin dp.
- `cmake/MuscleFypp.cmake` e `include/muscle_common.fypp` aceptan `sp`, `dp` o `sp;dp` (no vacío).
- Lo que tiene un «nombre por defecto» dp existe sólo si se genera dp (`#:if 'dp' in REAL_KINDS`): los alias de
  `muscle_tensor_aliases` y su reexportación en `muscle_tensors`, el genérico `QUIET_NAN` (`muscle_math_fp`), `ADJ_KAPPA_MAX`
  (`muscle_math_inverses`), `I + I`, `I - I` y `-I` de la identidad sin escala (devuelven `iden_2OS_dp`, D-014) y las tolerancias dp
  de Drucker-Prager. Con `sp;dp` el código generado no cambia (`tools/gen_snapshot.sh`: 141 archivos idénticos, 2 con líneas
  `public` reordenadas, 0 cambiados).
- **Alcance de los tests:** casi toda la suite usa dp como verdad en el host (sp contra dp, referencias dp, tensores dp
  completos): 50 de 85 ejecutables no compilan sin dp, y reescribirlos quitaría la comparación sp/dp, que es su verificación
  principal. Un build sin dp compila los tests `target` (por caso, `target_cases.py` ya recibe los kinds) y los registrados con
  `add_muscle_fypp_test(... WITHOUT_DP)` (15: math, smoke, lotes, API de punto, init); los demás no se registran
  (`MUSCLE_TESTS_DP` en `tests/CMakeLists.txt`; quien use el target de un test sin esa marca comprueba `if(TARGET ...)`). La suite
  completa y la verificación de cada cambio siguen siendo `sp;dp`.
- `tests/materials/muscle_test_solver_sequence.f90` pasa de tensores dp a arreglos `real(dp)` (mismos números: las referencias no
  cambian), para que lo usen también los tests `target` de materiales sin dp.
- **GPU en Windows** (lo que hizo falta para medir): `cmake/MuscleGpu.cmake` ya no rechaza Windows (`/Qiopenmp
  /Qopenmp-targets:spir64`, la sintaxis de ifx allí); `tools/limit_run.ps1` reemplaza a `systemd-run` + `timeout` (un Job
  Object con tope de memoria para el comando y sus hijos, y el árbol de procesos muerto al límite de tiempo; código 124). Para
  correr en la GPU, `compiler\bin` de oneAPI va primero en el `PATH` (el `libiomp5md.dll` de conda no sirve para offload,
  PROBLEMAS).
**Descartadas:** sólo tensores y familias en la GPU de Windows (no valida ningún material en una GPU sin FP64);
`MUSCLE_GPU_REAL_KINDS` aparte (dp en CPU, sólo sp en el dispositivo: más plantillas tocadas, recomendada en su momento pero no
elegida).
**Consecuencias:** quien compile sin dp usa los nombres con sufijo (`ten_3D2Osym_sp`). Una plantilla nueva no puede suponer que
dp existe (`.claude/rules/fypp-templates.md`). En la GPU de Windows quedan 7 kernels sp de materiales que difieren de la CPU y
que en Linux pasan (PROBLEMAS; corregidos con un rodeo en D-048).
**Verificación:** sin dp, gfortran en Windows (CPU): compila sin avisos; pasan todos los tests registrados salvo
`math_kernels_target`, que se colgó por el interbloqueo intermitente de libgomp 16.2 en Windows (PROBLEMAS, conocido) y pasa en
la corrida GPU; gfortran en Linux (WSL): 52/52 sin avisos. Sin dp, ifx SPIR64 en la GPU de Windows: 24/31 tests `target` (los 7
de arriba). `sp;dp`, Debug: gfortran 133/133 e ifx 133/133 en Windows (ifx con `compiler\bin` de oneAPI primero en el `PATH`,
PROBLEMAS) y en Linux (`tools/check.sh --quick --ifx`); lint OK; GPU en Linux (WSL, NEO 26.05, ifx, código actual) 48/48 con
`tools/gpu_skip_tests.sh`. Sin `Release`: no cambian banderas de optimización ni de punto flotante.
**Ampliación (2026-11-21, para medir en la GPU de Windows):** los benchmarks ya no exigen dp. Sin dp se compilan los escritos
para cualquier kind (álgebra lineal pequeña en CPU y en GPU, `bench_linalg_gpu` con el `use` de las inversas generado por kind, y
los lotes `bench_batch_gpu_*`); `spectral`, `closest_point_scalability` y `kin_kernel` usan dp por nombre y se omiten con un aviso
(6 benchmarks sin dp, 14 con `sp;dp`; los dos builds sin avisos). `bench_linalg_gpu` corre completo en la GPU de Windows.

## D-048 — Rodeo del IGC de Windows: `mat_update` trabaja sobre una copia local de `strain` (2026-11-21)

**Contexto:** con el build sin dp (D-047), 7 de 31 tests `target` de materiales sp fallaban en la GPU de Windows (driver
32.0.101.7092, UHD 770) y pasaban en Linux con el mismo código (PROBLEMAS): la historia viscoelástica (`cp_kelvin_hill48_swift`,
`cp2_maxwell_vm_bilinear`), NaN y otros status (`cut_yld2004_ludwik`) y la tangente de los `tm_*`. Las banderas de ifx en un
build con GPU son las mismas en los dos sistemas, el error es determinista y el IGC de Windows no tiene las palancas de
diagnóstico de Linux. Imprimiendo la salida de un punto se vio que, en el dispositivo, el argumento `strain` (`intent(in)`) de
`mat_update` sale del return mapping con la tensión que éste escribió en `stress`; todo lo que se lee de `strain` después sale
mal. Con una copia local de `strain` los tres patrones pasan (probado sobre copias de los módulos generados, enlazadas en lugar
de las de la biblioteca). Interpretación, sin reproductor mínimo: el IGC de Windows ubica el `strain` y el `stress` de quien
llama en la misma memoria privada.
**Decisión del usuario (2026-11-21: «Implementalo … que quede claro en el código que ese rodeo es por este problema»):**
`src/materials/muscle_material_kernel.fypp`, variante de deformación pequeña de `mat_update` (con y sin viscoelasticidad): copia
`strain_in = strain` al entrar; el return mapping y `strain_e` usan la copia, y el comentario junto a la declaración explica el
rodeo y cita esta decisión. Seis números por punto; en CPU no cambia ningún resultado. Fila nueva en la tabla de rodeos vigentes
de PROBLEMAS y regla en `.claude/rules/gpu-static-dispatch.md`.
**Consecuencias:** `tm_rk_vm_sp` y `tm_jcfull_vm_vocemod_sp`, excluidos de la GPU desde la Fase 8 (otros iterados), pasan con este
código en Linux y en Windows y salen de `tools/gpu_skip_tests.sh` (no se midió si ya pasaban sin el rodeo, tras D-043). Las
cinemáticas finitas (otra variante de `mat_update`) no mostraron el problema y no se tocaron.
**Verificación:** GPU de Windows (build sin dp): 31/31 tests `target`, más los 2 que se excluían; GPU de Linux (`sp;dp`, WSL, NEO
26.05): 50/50 (los 48 de siempre más esos 2). CPU, Debug `sp;dp`: Windows gfortran 133/133 (un cuelgue del interbloqueo conocido
de libgomp en `family_target_hard_dp`, que pasa 5/5 al repetirlo) e ifx 133/133; Linux gfortran 133/133 e ifx 133/133
(`tools/check.sh --quick --ifx`); lint OK. (Un apóstrofo del comentario nuevo daba un aviso de `cpp` con gfortran en Linux:
se reescribió; las corridas de Windows son de antes de ese cambio, que sólo toca el comentario.)

## D-049 — Factor 2 de los cortes en la fila de consistencia del jacobiano de `closest_point_2` (2026-11-23)

**Contexto:** la fila 7 del jacobiano 7x7 de `closest_point_2` (`a(7, j)`, la derivada de f respecto de la componente Voigt j
de la deformación plástica) se armaba con las componentes de `-C:n`. Con Voigt tensorial, la componente unitaria de corte
`e_j` contiene ij y ji, así que \( -(\mathbb{C}:\mathbf{n}):\mathbf{e}_j \) lleva un factor 2 en los cortes (marcado en
PROBLEMAS desde el plan R, R6; el usuario lo dejó pendiente el 2026-11-09 porque cambia resultados). El punto fijo era el
correcto, pero el Newton no era exacto: convergencia lineal en cuanto el paso tiene cortes. El experimento de GPU de
2026-11-22/23 (worktree aparte, sin `src/`) lo midió en el banco de lote de los materiales cp2 (sp, UHD 770): con sólo esta
corrección, iteraciones medias cpb06_vocemod 3,34 → 2,46, cpb06_ludwik 5,74 → 4,87, cpb06ex2 5,27 → 4,45, yld2004 84,0 → 76,1
(idénticas a las de un Newton reducido exacto) y tiempo de lote −8 % a −39 % en los 8 materiales cp2.
**Decisión del usuario (2026-11-23: «quiero corregir el tema de la tangente … hacer el commit y un pr»):**
`src/solvers/muscle_closest_point_2_body.fypp`: `a(7, 1:3) = (-C:n)(1:3)`, `a(7, 4:6) = 2 (-C:n)(4:6)`; el resto del sistema
(columnas por la acción sobre cada componente unitaria, residuos en componentes almacenadas) ya era correcto. La tangente
consistente (`muscle_closest_point_tangent.fypp`, compartida con `closest_point`) se arma con operadores de tensores y no
tenía el error.
**Consecuencias:** cambian los iterados y el número de iteraciones de `closest_point_2`; el estado convergido sólo cambia
dentro de la tolerancia del Newton. Tests: `test_mat_return_mapping` deja de exceptuar a cp2 (retorno radial exacto en 2
iteraciones con la tolerancia de `closest_point`, convergencia cuadrática del paso Hill grande) y `TOL_TAN_dp` baja de 5e-10 a
1e-13 (el 4,4e-11 era de cp2; ahora máximo 2,8e-15); los casos de secuencia de cp2 vuelven al tope por defecto de 20
iteraciones (máximo medido 13, yld2004; reemplaza los topes 25–30 de cp2 de D-041). PROBLEMAS: fila corregida; README: la
tabla de solvers ya no lo cita (sigue recomendando `closest_point` por la falta de \( \Delta\gamma \ge 0 \), D-018.10c).
**Verificación:** los tests nuevos fallan sin la corrección (retorno radial y convergencia cuadrática de cp2, sp y dp). Con
ella, CPU Debug `sp;dp`: Windows gfortran 133/133 e ifx 133/133; Linux (WSL) gfortran 133/133 e ifx 133/133
(`tools/check.sh --quick --ifx`), lint OK; GPU Intel de Linux (SPIR64, Debug `sp;dp`): 50/50 tests `target`. Mutaciones de las
dos líneas nuevas (`tools/mutation_check.py solvers --only ...`): 4 de 4 detectadas por los unitarios.

## D-050 — Descomposición espectral sin índices en tiempo de ejecución y Hessiana espectral con la identidad simétrica (2026-11-25)

**Contexto:** el experimento de rutinas espectrales (2026-11-23/24, worktree aparte; notas locales no versionadas, las cifras que sostienen la decisión están aquí) midió
alternativas a `spectral_decomposition` y `spectral_hessian`, solas en CPU y en la GPU Intel (UHD 770, sp), y luego dentro
de los kernels de material. Dos problemas de dispositivo: (1) en `spectral_decomposition`, las columnas y entradas elegidas
en tiempo de ejecución (`V(:,a)`, `l(b+1)`, el ordenamiento con intercambios) hacen que IGC guarde `V` y `l` en memoria
privada, direccionada con un puntero de 64 bits por carril; (2) `spectral_hessian` sumaba seis productos `.tdotsym.` de
cuarto orden: unos 128 registros y SIMD8.
**Decisión del usuario (2026-11-25, plan de la rama `perf/closest-point-cg`):**
- `spectral_decomposition`: las mismas operaciones con índices literales y selecciones (`merge`): el autovector más
  separado y el par restante se ubican con `merge` según `top`, y el orden descendente es una red de tres
  comparaciones-intercambios (`order_pair`, sin intercambio en empates). Mismos resultados: bit a bit con gfortran (-O0 y -O2, sp y dp) en 1,1 millones
  de casos por kind (empates, autovalores repetidos, escalas 1e-10 a 1e10, NaN), sin trampas de punto flotante nuevas
  (revisión del paso); en el experimento, memoria privada 0 y −32 % de tiempo en GPU medida sola (cifras del worktree, no
  repetidas en esta rama).
- `spectral_hessian`: el término del par (1,3) se escribe con la identidad
  \( \sum_a E_a \otimes E_a + 2\sum_{a<b} N_{ab} \otimes N_{ab} = I_{sym} \): cinco productos por componente almacenada,
  desenrollado desde el layout, sin temporales de cuarto orden. Difiere de la suma explícita en hasta 9 ε relativo a la entrada
  mayor (2e5 casos dp con autovalores repetidos); contra cuádruple precisión 3,6 ε, el mismo orden que la anterior. En el
  experimento: 1,3–1,6 veces más rápida en CPU y, en GPU, SIMD16 con ~70 registros en lugar de SIMD8 con 128.
- `spectral_theta` (pública): los tres factores \( \theta_{ab} \) (diferencia dividida o su límite con `REPEATED_TOL`),
  para los criterios que arman la Hessiana en otra base (la Hessiana aplicada de los solvers sin matriz), de modo que el
  umbral de autovalores repetidos quede en un solo lugar. Su primer usuario llega con la Hessiana aplicada (paso siguiente).
**Consecuencias:** cambian en pocos ε las Hessianas de CPB06, CPB06ex2 y Yld2004 (y con ellas los iterados del Newton, dentro
de su tolerancia); nada cambia de API. El límite de precisión de \( \theta_{ab} \) cerca de `REPEATED_TOL` (≈3e-5 relativo en
sp, 1e-8 en dp) sigue igual y queda documentado en la rutina, con dos mejoras posibles no hechas (umbral \( \sqrt\epsilon \),
diferencia dividida sin cancelación dada por el criterio). Descartadas en el experimento: Cayley-Hamilton para la Hessiana
(1e11–1e15 ε) y las variantes que no mejoraban la GPU.
**Verificación:** test nuevo de `spectral_theta` (diferencia dividida, límite dentro de la banda, justo fuera, banda relativa a
los autovalores extremos y no al intermedio, tensor nulo; contra las fórmulas en dp) en `math-math_spectral_kinds`; los tests
existentes de la descomposición y de la Hessiana (\( \mathrm{tr}(S^3) \) contra su forma cerrada, a varias escalas y
multiplicidades) pasan sin cambiar tolerancias. CPU Debug `sp;dp`: Windows gfortran 133/133 e ifx 133/133; Linux (WSL)
gfortran 133/133 e ifx 133/133 (`tools/check.sh --quick --ifx`), lint OK; GPU Intel de Linux (SPIR64, Debug `sp;dp`): 50/50
tests `target`. Mutaciones de las líneas cambiadas (`tools/mutation_check.py math --only ...`, 184): 169 detectadas por los
unitarios; 3 sólo por `math_reference` (comparaciones `>=`/`>` de la descomposición que sólo cambian el resultado en empates
exactos, los que esa referencia guarda); 12 equivalentes: 5 divisores de la rama que `merge` descarta, 4 que sólo cambian
algo en empates (`>=`/`>` y `<`/`<=` de selecciones y del ordenamiento) o en el límite del umbral `small`, el umbral `small`
2 → 3 (las dos fórmulas de la tangente coinciden ahí) y `pq/diff` → `pq*diff` en esa rama (|tg| ≤ 1e-15, por debajo del
redondeo); y `l(1) + l(2)` en lugar de `l(1) - l(2)` en `top`, igual porque la traza del desviador es 0.

## D-051 — Producto Hessiana-vector de los criterios de fluencia (`yield_hess_prepare` / `yield_hess_apply`) (2026-11-25)

**Contexto:** el experimento de solvers sin matriz (2026-11-24/25, worktree aparte) midió un closest point que resuelve cada
corrección de Newton con gradiente conjugado (paso siguiente de la rama `perf/closest-point-cg`). Ese solver sólo necesita la
segunda derivada del criterio aplicada a tensores, \( \partial^2\sigma_{eq}/\partial\boldsymbol\sigma^2 : \mathbf{x} \), no
la Hessiana armada: en los criterios espectrales, armarla (suma de productos de cuarto orden y dos pull-backs por
transformación) es lo más caro del kernel y lo que más registros usa en GPU.
**Decisión del usuario (2026-11-25, plan de la rama):** dos genéricos nuevos de la familia `yield`, en `muscle_yield_laws`, que
cada criterio aporta junto a un tipo `yield_<m>_hd_<k>` con los datos del producto:
- `call yield_hess_prepare(prm, sigma, f, df, hd)`: tensión equivalente y gradiente (las mismas operaciones que las
  funciones, con helpers compartidos `yield_cpb06_equivalent` y `yield_cpb06ex2_equivalent`: mismos bits con gfortran;
  con el modelo rápido de ifx, D-042, pueden diferir en pocos ulp y el test admite 8 ε) y los datos del producto, con
  una sola descomposición espectral por transformación;
- `yield_hess_apply(prm, hd, x)`: la segunda derivada aplicada a `x`, para cualquier número de tensores.
von Mises, Hill48 y Drucker-Prager guardan la segunda derivada (21 valores; el producto es `ddf .ddot. x`). CPB06, CPB06ex2
y Yld2004 guardan los autovectores, las segundas derivadas principales y los \( \theta_{ab} \) (`spectral_theta`, D-050):
el producto transforma x con la misma transformación que la tensión (`yield_lin_apply` en CPB06 y CPB06ex2, la de
Yld2004 en Yld2004, para que el producto sea simétrico como la Hessiana armada), lo pasa a la base propia
(`yield_eig_coords`), aplica allí la Hessiana espectral
(`yield_eig_hess`: \( z_{aa} = \sum_b \phi_{ab} y_{bb} \), \( z_{ab} = \theta_{ab} y_{ab} \)) y vuelve
(`yield_eig_back`, \( \mathbf{L}^T : \mathbf{V}\mathbf{Z}\mathbf{V}^T \)), helpers nuevos de `muscle_yield_anisotropic`;
CPB06ex2 suma su término mixto con los dos términos del gradiente y Yld2004 su término cruzado acoplando las diagonales de
las dos bases. No entran en `ModelFamily.funcs` de `muscle_meta.py`: son una subrutina con un tipo propio por modelo, que el
generador de tests `target` por familia no sabe llamar; su ejecución en GPU la cubren los materiales del solver que los usa.
Descartado: un módulo aparte (como en el experimento) y las variantes de acumulación de la Hessiana armada (dan resultados
erróneos en la GPU Intel por el recorte de kernels de IGC, PROBLEMAS).
**Consecuencias:** un criterio nuevo debe aportar el tipo y los dos procedimientos (`pages/contributing.md`). Nada existente
cambia de comportamiento (las funciones de CPB06 y CPB06ex2 sólo pasan a usar el helper de la tensión equivalente, con las
mismas operaciones). Sin test en el dispositivo hasta el paso del solver con gradiente conjugado (ESTADO_OPTIMO §7.8).
**Verificación:** test nuevo `test_hess_apply` en `plasticity-yield_criteria-yield_kinds`, contra las funciones de la familia
(otra ruta: la segunda derivada armada, comprobada con diferencias centrales en `test_model_fd`) en los 32 estados generales,
los hidrostáticos (exactos y con ruido de redondeo) y el tensor nulo, con todos los juegos de parámetros: f y df con 0 ε
(gfortran; tolerancia 8 ε), el producto con 13 ε en sp y 15 en dp (tolerancia 64 ε) y su simetría
\( \mathbf{y} : (\mathbb{H} : \mathbf{x}) = \mathbf{x} : (\mathbb{H} : \mathbf{y}) \) con 20 y 18 ε (tolerancia 64 ε). CPU Debug
`sp;dp`: Windows gfortran 133/133 e ifx 133/133; Linux (WSL) gfortran 133/133 e ifx 133/133 (`tools/check.sh --quick --ifx`),
lint OK; GPU Intel de Linux (SPIR64, Debug `sp;dp`): 50/50 tests `target` (los kernels nuevos sólo compilan ahí, ESTADO_OPTIMO §7.8). Mutaciones de las líneas nuevas (`tools/mutation_check.py yield --only ...`, 516): 509 detectadas por los unitarios,
2 no compilan y 5 sobreviven: 3 en la rama de \( \Phi = 0 \) de CPB06ex2 (`g`, `gp` o `cross` en 1 en lugar de 0:
equivalentes, el término mixto sigue siendo 0 con los otros dos factores nulos) y 2 que cambian la guarda `phi == 0` por
`phi == 1` (CPB06 y Yld2004: en el tensor nulo la guarda es redundante, las derivadas principales ya son 0; sólo cambiaría el
resultado con \( \Phi \) escalado exactamente igual a 1, que ningún estado del test alcanza; la misma guarda de
`yield_ddstress_eq` está en igual situación).

## D-052 — Solver `closest_point_lu`: el closest point sin inversas (2026-11-25)

**Contexto:** `closest_point` calcula cada corrección de Newton con \( \mathbb{H} = (\mathbb{C}^{-1} + \Delta\gamma\,
\partial^2 f/\partial\boldsymbol\sigma^2)^{-1} \): dos inversas 6x6 por iteración (`M66INV` de la elasticidad y de la
Hessiana algorítmica) y otra en la tangente. El experimento `wt-lu` (2026-11-22) escribió la misma iteración como un sistema
bordeado 7x7 sin inversas; el de `wt-spec` (2026-11-24/25) lo midió frente a los otros closest point en CPU y GPU.
**Decisión del usuario (2026-11-25, plan de la rama `perf/closest-point-cg`):** solver nuevo `closest_point_lu` (prefijo de
material `cplu`), sin cambiar `closest_point`. Con \( \mathbb{B} = \mathbb{I} + \Delta\gamma\,(\partial^2 f/\partial
\boldsymbol\sigma^2):\mathbb{C} \) vale \( \mathbb{H} = \mathbb{C}:\mathbb{B}^{-1} \), y la corrección de `closest_point` es la
solución de
\( \begin{bmatrix} \mathbb{B} & -\mathbf{n} \\ (\mathbb{C}:\mathbf{n}) & h \end{bmatrix}
\begin{bmatrix} \delta\boldsymbol\varepsilon^p \\ \delta\Delta\gamma \end{bmatrix} =
\begin{bmatrix} \mathbf{r} \\ f \end{bmatrix} \)
(`LU7SOLVE`, componentes de almacenamiento: la fila \( \mathbb{C}:\mathbf{n} \) lleva el factor 2 de los cortes, como D-049);
el resto de la iteración (predictor elástico, relajación, recorte \( \Delta\gamma \ge 0 \), test de convergencia, límites) es
el de `closest_point`, así que los iterados coinciden salvo redondeo. La tangente consistente es la misma, con una sola
inversa 6x6 (de \( \mathbb{B} \)) y sin invertir la elasticidad.
**Medido (en el experimento; cifras no repetidas en esta rama):** CPU (gfortran Release, dp, un hilo, mínimo de 7 rondas intercaladas, 20 000 puntos): el closest
point más rápido para todos los criterios, con entre 5 y 21 % menos tiempo que `closest_point` (von Mises 20,7 contra
24,8 ms; Hill48 26,6 contra 33,7; CPB06 53,9 contra 57,9; CPB06ex2 149 contra 157; Yld2004 332 contra 361). GPU Intel (sp): entre `closest_point` y el gradiente conjugado de la misma rama.
**Consecuencias:** el registro de prueba cubre cada criterio y ley de endurecimiento con `closest_point_lu` (prefijo `cplu`,
también el caso Maxwell), con su test de secuencia, el retorno radial y la convergencia cuadrática (`mat_return_mapping`) y los
pasos anisótropos de `mat_cp_anisotropic`, el sistema singular (`mat_cp2_singular`, que ahora corre con `cp2` y `cplu`: deja el
iterado sin cambios y termina en `STATUS_NOT_CONVERGED`, donde `closest_point` propagaría ceros o NaN de `.inv.`) y un test
`target` (`cplu_cpb06ex2_swift`). README (tabla de solvers), glosario (`cplu`), `contributing.md` y la página principal de
FORD. Pendiente, de rendimiento y no de corrección: los bucles del sistema y de la tangente usan subíndices en tiempo de
ejecución (`e_basis%vals(j)`, `a(j, j)`), que en la GPU Intel mandan los arreglos a memoria privada (D-035, D-050); se
midió así y se deja igual que `closest_point_2`.
**Verificación:** CPU Debug `sp;dp`: Windows gfortran 136/136 e ifx 136/136; Linux (WSL) gfortran 136/136 e ifx 136/136
(`tools/check.sh --quick --ifx`), lint OK; GPU Intel de Linux (SPIR64, Debug `sp;dp`): 51/51 tests `target`, con
`cplu_cpb06ex2_swift` en sp (los dp se excluyen como los demás, `tools/gpu_skip_tests.sh`). Mutaciones del cuerpo
(`tools/mutation_check.py solvers --only ...`, 65): 51 detectadas, 3 no compilan y 11 sobreviven: 5 que sólo cambian algo en
empates (`<`/`<=` en los tests de convergencia, en el predictor elástico, en el recorte de \( \Delta\gamma \) y en el umbral de
la tangente), 1 equivalente (`strain + strain_p` en la tangente elástica, que no depende de la deformación con la elasticidad
lineal ni con la congelada) y 5 en las salvaguardas del Newton copiadas de `closest_point` (el factor 0,75 de las iteraciones
10/20/30/40 y del recorte, el valor del recorte): cambian el camino de las iteraciones, no la solución convergida que comprueban
los tests.

## D-053 — Solver `closest_point_cg`: el closest point sin matriz, por gradiente conjugado (2026-11-25)

**Contexto:** en la GPU Intel (UHD 770, sp) los closest point con criterios espectrales son lentos porque cada iteración arma
la segunda derivada del criterio (21 valores, más sus pull-backs) y la matriz del Newton: muchos valores vivos, spill y
kernels grandes; sobre el tamaño en que IGC deja de expandir en línea (PROBLEMAS) el kernel se vuelve mucho más lento y
algunas variantes dan resultados erróneos. El experimento `wt-spec` (2026-11-24/25) probó un closest point sin matriz.
**Decisión del usuario (2026-11-25, plan de la rama `perf/closest-point-cg`):** solver nuevo `closest_point_cg` (prefijo
`cpcg`), sin cambiar `closest_point`. La iteración es la de `closest_point`; la corrección
\( \delta\Delta\gamma = (f - (\mathbb{C}:\mathbf{n}):\mathbf{y}_r)/((\mathbb{C}:\mathbf{n}):\mathbf{y}_n + h) \),
\( \delta\boldsymbol\varepsilon^p = \mathbf{y}_r + \delta\Delta\gamma\,\mathbf{y}_n \) sale de dos soluciones del sistema
simétrico y definido positivo (para un criterio convexo)
\( (\mathbb{C} + \Delta\gamma\,\mathbb{C}:\partial^2 f/\partial\boldsymbol\sigma^2:\mathbb{C}):\mathbf{y} = \mathbb{C}:\mathbf{b} \),
\( \mathbf{b} = \mathbf{r}, \mathbf{n} \), por gradiente conjugado con los productos `yield_hess_apply` (D-051): ni la segunda
derivada ni ninguna matriz se arman en la iteración. Como máximo 12 pasos (6 en aritmética exacta; el redondeo puede retrasar
la terminación) hasta un residuo relativo de 8 ε: el Newton admite una corrección inexacta. La tangente consistente es la de
`closest_point_lu` (una inversa 6x6, la segunda derivada armada una vez por punto), que pasa a un include compartido por los
dos, `muscle_closest_point_b_tangent.fypp` (como `muscle_closest_point_tangent.fypp` con `closest_point` y
`closest_point_2`).
**Medido (en el experimento; cifras no repetidas en esta rama):** GPU Intel UHD 770 (sp, 100 000 puntos, banco de lote):
von Mises 2,2 ms, Hill48 4,1, Drucker-Prager 3,6, CPB06 6,3 (Voce) y 9,0 (Swift), CPB06ex2 21,8 (115 con `closest_point`),
Yld2004 48 (282 con `closest_point`); kernels entre 35 y 45 % más chicos que los de `closest_point`, ninguno sobre el
umbral de recorte de IGC. Los de `closest_point` con CPB06ex2 y Yld2004 sí lo superan, y eso explica parte de la
diferencia: sin el umbral (`IGC_KernelTotalSizeThreshold`, sólo para diagnosticar) `closest_point` con Yld2004 tarda 98 ms. CPU
(gfortran Release, dp, un hilo): entre 1,0 y 2,3 veces el tiempo de `closest_point_lu` (Hill48 60,8 contra 26,6 ms, Yld2004
575 contra 332). En una NVIDIA RTX 5060 (gfortran 15 con offload `nvptx`, tiempos absolutos no representativos: el código de
gfortran usa un carril por warp) el orden se repite: el más rápido con CPB06 (−28 % frente a `closest_point_lu`), CPB06ex2
(−33 %) y Yld2004 (−24 %).
**Consecuencias:** en la GPU, `closest_point_cg` es el closest point recomendado; en la CPU, `closest_point_lu` (README). El
registro de prueba cubre cada criterio y ley de endurecimiento con `cpcg` y el caso Maxwell; tests: secuencia propia, retorno
radial y convergencia cuadrática (`mat_return_mapping`), pasos anisótropos de `mat_cp_anisotropic` y un test `target`
(`cpcg_yld2004_swift`, que además ejecuta en el dispositivo los productos Hessiana-vector de D-051). ESTADO_OPTIMO §7.8 queda
cerrado con él. Los incrementos grandes de CPB06 (100 a 1000 deformaciones de fluencia, los sistemas peor condicionados
de los tests) de `mat_cp_anisotropic` corren ahora con `cp`, `cplu` y `cpcg`. El gradiente conjugado se detiene en una
dirección con \( \mathbf{p}:\mathbb{K}:\mathbf{p} \le 0 \) (imposible con un criterio convexo y \( \Delta\gamma \ge 0 \)).
**Verificación:** CPU Debug `sp;dp`: Windows gfortran 139/139 e ifx 139/139; Linux (WSL) gfortran 139/139 e ifx 139/139
(`tools/check.sh --quick --ifx`), lint OK; GPU Intel de Linux (SPIR64, Debug `sp;dp`): 52/52 tests `target`, con `cpcg_yld2004_swift`
en sp. Mutaciones del cuerpo (`tools/mutation_check.py solvers --only ...`, 48): 30
detectadas, 8 no compilan y 10 sobreviven: 6 que sólo cambian algo en empates (`<`/`<=` en la convergencia del Newton, en el
predictor, en el recorte, en la parada del gradiente conjugado y en la guarda de \( \mathbf{p}:\mathbb{K}:\mathbf{p} \)), 1
equivalente (la tangente elástica no depende de la deformación) y 3 en las salvaguardas del Newton de `closest_point` (el factor
0,75 del recorte y el valor del recorte, que cambian el camino y no la solución). Las de `CG_MAX` y `CG_TOL` se detectan.

## D-054 — Solver `closest_point_chol`: el closest point con una factorización de Cholesky 6x6 (2026-11-26)

**Contexto:** el experimento `wt-spec` (2026-11-24/25) probó, junto al gradiente conjugado (D-053), resolver los dos sistemas
de la corrección con la matriz \( \mathbb{K} = \mathbb{C} + \Delta\gamma\,\mathbb{C}:\partial^2 f/\partial\boldsymbol\sigma^2:
\mathbb{C} \) armada y factorizada una vez por iteración (la alternativa directa al gradiente conjugado).
**Decisión del usuario (2026-11-25, plan de la rama `perf/closest-point-cg`):** solver nuevo `closest_point_chol` (prefijo
`chol`), sin cambiar `closest_point`. La iteración y la corrección son las de D-053; \( \mathbb{K} \) se arma en componentes de
Mandel (cortes por \( \sqrt 2 \): allí es una matriz simétrica y la doble contracción el producto escalar) y se factoriza por
Cholesky sin pivoteo, con todos los bucles desenrollados con subíndices literales (en la GPU la matriz queda en registros). Una
factorización que falla (pivote no positivo o no finito) deja el iterado sin cambios. La tangente consistente reusa la misma
factorización (siete soluciones: las seis componentes unitarias y \( \mathbf{n} \)).
**Medido (en el experimento; cifras no repetidas en esta rama):** GPU Intel UHD 770 (sp, 100 000 puntos): von Mises 2,9 ms
(2,2 con `closest_point_cg`), Hill48 4,8 (4,1), Drucker-Prager 5,0 (3,6), CPB06 con Voce modificado 9,3 y con Swift 13,2 (6,3 y 9,0);
con CPB06ex2 y Yld2004 espectral el kernel supera el umbral de recorte de IGC y da resultados erróneos (PROBLEMAS). CPU: más lento que
`closest_point_lu` (von Mises 37,0 contra 20,7 ms, Yld2004 401 contra 332).
**Consecuencias:** no es el recomendado en ninguna plataforma con los criterios actuales en forma espectral; en la GPU Intel se
debe usar `closest_point_cg` con CPB06ex2 y Yld2004 (README, FORD del solver). Se incluye porque con Yld2004 en forma
polinómica (paso siguiente de la rama) fue el más rápido de la GPU Intel en el experimento. El registro de prueba cubre cada
criterio y ley de endurecimiento con `chol` y el caso Maxwell; tests: secuencia propia, retorno radial y convergencia
cuadrática, pasos anisótropos e incrementos grandes de `mat_cp_anisotropic` y un test `target` (`chol_cpb06_vocemod`, bajo el
umbral de IGC). La rama de la factorización que falla no es alcanzable con los criterios actuales (convexos, \( \Delta\gamma
\ge 0 \)); si ocurriera, el Newton repetiría la misma factorización hasta `iter_nw` y terminaría en `STATUS_NOT_CONVERGED`.
Duplicación conocida: el `SOLVE` de `closest_point`, `closest_point_lu`, `closest_point_cg` y `closest_point_chol` es el
mismo salvo la documentación; sacarlo a un include común es un refactor aparte (con `tools/gen_snapshot.sh`).
**Verificación:** CPU Debug `sp;dp`: Windows gfortran 142/142 (el cuelgue intermitente de `gpu-family_target_hard_sp`,
PROBLEMAS, pasó al repetirlo) e ifx 142/142; Linux (WSL) gfortran 142/142 e ifx 142/142 (`tools/check.sh --quick --ifx`), lint
OK; GPU Intel de Linux (SPIR64, Debug `sp;dp`): 53/53 tests `target`, con `chol_cpb06_vocemod` en sp. Mutaciones del cuerpo
(`tools/mutation_check.py solvers --only ...`, 79): 61 detectadas, 5 no compilan y 13 sobreviven: 5
que sólo cambian algo en empates (convergencia, recorte, umbral de la tangente, predictor), 3 equivalentes o en un borde exacto
(la tangente elástica no depende de la deformación; `huge(2.0)` es `huge(1.0)`; `d < huge` contra `d <= huge`), 2 en la rama de
la factorización que falla (`dinv` inicial; aceptar un pivote exactamente nulo), no alcanzable con los criterios actuales, y 3
en las salvaguardas del Newton de `closest_point`.

## D-055 — Criterio `yld2004p`: Yld2004-18p en forma polinomial (2026-11-26)

**Contexto:** Yld2004-18p (`yld2004`) evalúa \( \phi = \sum_{i,j} |\lambda^\prime_i - \lambda^{\prime\prime}_j|^a \) con dos
descomposiciones espectrales, y sus derivadas con las reglas espectrales (D-032, D-050): en la GPU Intel es el criterio más
caro y el de kernels más grandes. Para a par, Soare y Barlat (2011, Eur. J. Mech. A/Solids 30, 807-819) lo escriben sin
autovalores: \( \phi = \sum_p (-1)^p \binom{a}{p} Q_{a-p}(\mathbf{S}^\prime) Q_p(\mathbf{S}^{\prime\prime}) \), con las sumas de
potencias \( Q_p = \mathrm{tr}(\mathbf{S}^p) \) por las identidades de Newton. El experimento `wt-spec` (2026-11-25) verificó la
forma y su precisión (Python: f ≤ 1,3 ε, gradiente ≤ 3 ε, producto Hessiana-vector ≤ 90 ε relativo a su tamaño, en sp; la
derivación contra diferencias finitas en cuádruple precisión, 3e-31) y la midió en la GPU.
**Decisión del usuario (2026-11-25 y 2026-11-26):** criterio nuevo `yld2004p` (módulo `muscle_yield_yld2004p`), con los mismos
parámetros e init que `yld2004` y exponentes a ∈ {2, 4, 6, 8} (otro valor: `STATUS_INVALID_PARAMETER`); `yld2004` no cambia.
Las derivadas van por los invariantes, no por las componentes como en el artículo: \( Q_p \) y sus derivadas respecto de
\( (I_1, I_2, I_3) \) son recurrencias escalares desenrolladas por exponente, y el gradiente y el producto Hessiana-vector (D-051)
salen de \( \partial I_a/\partial\mathbf{S} \) y \( \partial^2 I_a:\mathbf{y} \) en forma cerrada; la Hessiana armada, de seis
productos sobre una base ortonormal. Escala por potencia de dos como `yld2004` (D-017.10c), después de las transformaciones
lineales (que eliminan la presión: escalar la tensión dejaría las imágenes de un estado casi hidrostático diminutas y sus
potencias de grado 8 subnormales en sp, lo encontró la revisión); \( \phi = 0 \) da derivadas nulas, una tensión NaN da NaN
(como la forma espectral) y un exponente rechazado por el init da una tensión equivalente NaN.
Las funciones `yield_yld2004_deviatoric_block` y `yield_yld2004_linear_transform_3D` de `muscle_yield_yld2004` pasan a ser
públicas para compartirlas. Los pesos \( (-1)^p\binom{a}{p} \) son `parameter` de Fortran (datos de FYPP, sin lógica, D-020).
**Medido (en el experimento, con a ∈ {2, 6, 8}; cifras no repetidas en esta rama):** GPU Intel UHD 770 (sp, 100 000 puntos):
`closest_point_chol` 28,9 ms, `closest_point_cg` 30,7, `closest_point_lu` 34,1, `closest_point` 43,3 (contra 48,2 de
`closest_point_cg` con `yld2004` y 282 de `closest_point` con `yld2004`); ningún kernel sobre el umbral de recorte de IGC.
Fijar un solo exponente achica el kernel un 15 % sin cambiar el tiempo. CPU: empate con la forma espectral. NVIDIA (gfortran,
orden relativo): `closest_point_lu` y `closest_point_cg` 15 a 36 % más rápidos que con `yld2004`.
**Consecuencias:** el registro de prueba cubre `yld2004p` con los ocho solvers que usan la familia `yield`; los tests comparan
`yld2004p` con `yld2004` (la misma función por otra ruta) además de las comprobaciones de la familia. Pendiente de rendimiento (no medido): la Hessiana armada
repite seis productos y con ellos los cofactores de las dos imágenes; guardarlos en los datos del producto la abarataría.
**Verificación:** tests nuevos en `plasticity-yield_criteria-yield_kinds`: `yld2004p` contra `yld2004` con los cuatro juegos (sus
exponentes y además a = 4), los estados escalados por 2^±24, un corte pequeño sobre una presión grande y el tensor nulo (f,
gradiente, Hessiana y producto; peores con gfortran: sp 1,7, 4,4, 69 y 140 ε; dp 1,8, 4,3, 19 y 48 ε); el init con exponentes
inválidos; todas las comprobaciones de la familia (nulo, genéricos, diferencias finitas, sp contra dp, homogeneidad, isótropo
= von Mises, producto Hessiana-vector). Materiales: los ocho solvers en sus tests de secuencia dentro de los límites de
`yld2004`, los pasos anisótropos de `mat_cp_anisotropic` con los valores publicados, `mat_init` con un exponente inválido,
`yld2004p_private_params` y dos tests `target` (`cpcg_yld2004p_swift`, `chol_yld2004p_swift`). Mutaciones del módulo
(`tools/mutation_check.py yield --only ...`, 552, antes de las correcciones de la revisión): 532 detectadas, 3 no compilan y
17 sobreviven, equivalentes (valores iniciales de los datos antes de un retorno temprano, que no cambian ninguna salida).
Tras las correcciones de la revisión (escalado después de las transformaciones, NaN), mutaciones de la rutina de evaluación
(36): 16 detectadas, 1 no compila y 19 sobreviven: 13 valores iniciales de los datos antes de un retorno temprano y 4 guardas
redundantes por su orden (equivalentes), `p == 1` en lugar de `p == 0` (sólo con \( \phi \) escalado exactamente 1, como en
D-051) y el valor de la rama de \( \phi \) negativo por redondeo, que ningún estado de los tests alcanza. El test del corte
pequeño sobre una presión grande falla con el escalado anterior (f = 0 en sp) y pasa con el corregido. CPU Debug `sp;dp`:
Windows gfortran 147/147 e ifx 147/147; Linux (WSL) gfortran 147/147 e ifx 147/147 (`tools/check.sh --quick --ifx`), lint OK;
GPU Intel de Linux (SPIR64, Debug `sp;dp`): 55/55 tests `target`, con `cpcg_yld2004p_swift` y `chol_yld2004p_swift` en sp.

## D-056 — Medición de los closest point y de `yld2004p` en la rama `perf/closest-point-cg` (2026-11-26)

**Contexto:** D-052 a D-055 citaban cifras del experimento `wt-spec`, cuyo código difería del de la rama (variantes de la
Hessiana con acumuladores, tres exponentes de la forma polinomial, sumas desenrolladas con lambdas de FYPP). Al cerrar la rama
se midió el código de la rama.
**Cómo:** GPU Intel UHD 770 (Linux/WSL, ifx, SPIR64, Release, sp): banco de lote `bench_batch_gpu_<material>_sp`, 100 000
puntos, mínimo de 5 repeticiones, verificación de 1000 puntos contra la CPU (1 o 2 en el borde de la tolerancia del banco,
como siempre), tamaño expandido del kernel (`IGC_PrintControlKernelTotalSize`) y spill. CPU (Linux/WSL, gfortran 15 Release,
dp, un hilo fijo en un núcleo, 20 000 puntos): mínimo de 7 a 19 rondas intercaladas (WSL2 da tiempos bimodales, con la
mediana hasta 2 veces el mínimo; los casos que no cayeron en el modo rápido se repitieron).
**Resultados** (ms; GPU / CPU):

| Criterio | `closest_point` | `closest_point_lu` | `closest_point_cg` | `closest_point_chol` |
|---|---|---|---|---|
| von Mises | 4,5 / 24,2 | 3,3 / **19,9** | **2,2** / 25,1 | 3,0 / 36,3 |
| Hill48 | 6,1 / 32,8 | 4,8 / **26,1** | **4,1** / 60,4 | 4,9 / 47,6 |
| Drucker-Prager | 6,6 / — | 5,1 / — | **3,5** / — | 4,9 / — |
| CPB06 (Voce mod.) | 10,3 / 54,6 | 9,5 / **50,5** | **6,3** / 60,4 | 9,1 / 64,0 |
| CPB06ex2 | 74,5 / 151 | 67,6 / **141** | **20,9** / 170 | 67,0 / 165 |
| Yld2004 | 77,5 / 343 | 59,3 / **308** | **47,3** / 576 | 59,7 / 377 |
| Yld2004 polinómico (`yld2004p`) | 49,4 / 396 | 37,9 / **362** | 42,9 / 601 | **37,0** / ≈680 (sólo modo lento) |

Tamaño expandido de los kernels en la GPU (umbral de recorte de IGC ≈ 110 000): con CPB06ex2 y Yld2004, `closest_point`,
`closest_point_lu` y `closest_point_chol` 113 000 a 121 000 (recortados, resultados correctos; sin el umbral CPB06ex2 baja a
30–34 ms y Yld2004 no cambia), `closest_point_cg` 63 000 y 72 000; con `yld2004p` 102 000 a 105 000 y 58 000 con
`closest_point_cg`.
**Conclusiones:** en la CPU, `closest_point_lu` es el más rápido con todos los criterios (7 a 20 % menos que `closest_point`);
en la GPU Intel, `closest_point_cg` con todos los criterios en forma espectral (1,6 a 3,6 veces menos que `closest_point`), y
con `yld2004p` `closest_point_chol` y `closest_point_lu` (37 ms, 36 % menos que con `yld2004`). En la CPU la forma espectral de
Yld2004 es 4 a 17 % más rápida que `yld2004p`. Diferencias con el experimento: `closest_point` con Yld2004 tarda 78 ms y no 282
(el experimento usaba una Hessiana con acumuladores que no entró; la Hessiana de D-050 es más barata), y Cholesky con
CPB06ex2 y Yld2004 espectral da resultados correctos (los erróneos venían de esa misma variante). La primera versión de
`yld2004p` en la rama sumaba con secciones de arreglos y bucles con índice variable: 5 376 bytes de memoria privada y 115 a
143 ms; con las sumas desenrolladas término a término, 0 bytes y los tiempos de la tabla. `closest_point_cg` con `yld2004p`
(42,9) sigue más lento que en el experimento (30,7): hipótesis, no medida, el cuarto exponente (kernel de 49 600 a 57 700).

## D-057 — nvfortran (NVIDIA HPC SDK) como compilador soportado, en CPU y con offload a GPU NVIDIA (2026-12-01)

**Estado:** Aceptada (decisión del usuario, 2026-12-01; trabajo de la rama de prueba `perf/tensors-compilers`).
**Contexto:** D-005 descartó OpenACC y CUDA Fortran, atados a un fabricante. nvfortran también compila OpenMP offload
estándar: con él la misma fuente corre en una GPU NVIDIA con tiempos representativos (gfortran nvptx es 10 a 25 veces más
lento que la Intel UHD 770, D-053).
**Decisión:** nvfortran 26.9 es un tercer compilador soportado, en CPU (`-DCMAKE_Fortran_COMPILER=nvfortran
-DCMAKE_C_COMPILER=nvc -DBLA_VENDOR=NVHPC`) y con `MUSCLE_GPU=NVPTX` (`-mp=gpu -gpu=<arch>`). No cambia D-005: sólo OpenMP
estándar en la fuente; lo propio de nvfortran son banderas (`cmake/MuscleCompiler.cmake`, `cmake/MuscleGpu.cmake`), las
cláusulas OpenMP 5.0 de `BATCH_LOOP` con el define `MUSCLE_GPU_NVHPC` y rodeos de sus errores en el código, cada uno en el
registro de soluciones provisionales de PROBLEMAS.
**Banderas:** Release sin `-fast` (la biblioteca no supone sus garantías de no NaN/Inf/subnormales); `-Munixlogical` en
todas las unidades (con la representación por defecto el código de dispositivo niega mal un lógico que viene de una
comparación); `-Mnovect` (el vectorizador de host reenrolla código desenrollado y se equivoca); `-Kieee` (comparaciones y
NaN IEEE). Sin `real128`: los 3 tests con verdad en precisión cuádruple no se registran (`MUSCLE_HAS_REAL128`).
**Tests:** evaluación estricta como el contrato de `cmake/MuscleCompiler.cmake` (`-Kieee -Mnofma`) y trampas de
operación inválida, división por cero y desborde (`-Ktrap=inv,divz,ovf`) en los tests que las piden.
**Verificado** (Linux/WSL y una RTX 5060, cc120, sp y dp): CPU 144/144; GPU sin LTO de dispositivo, tests target 38/38 y el
resto 17/17. El LTO de dispositivo (`-gpu=cc120,lto`) funciona y acelera 3 a 17 veces los criterios caros, pero enlazar
el registro completo tarda más de 2 h y 40 GB: sólo con registros reducidos.
**Consecuencias:** con nvfortran un arreglo que quien llama no mapeó no da error en la API por lotes (`pages/integration.md`);
UDTIO apagado; cada rodeo se revisa al cambiar de versión del compilador.

## D-058 — NaN e Inf probados por sus bits donde una bandera rápida borraría la prueba (2026-12-01)

**Estado:** Aceptada (decisiones del usuario 2026-11-27 en la rama de prueba `perf/tensors-compilers`, puntos 13 y 14;
llevada a dev el 2026-12-01).
**Contexto:** con banderas rápidas (gfortran `-Ofast`, ifx `-fp-model=fast=2`, nvfortran sin `-Kieee`) el compilador
supone que no hay NaN ni Inf y borra las pruebas por comparación (`x /= x`, `.not. (x <= y)`, `abs(x) <= huge(x)`):
`NORM_INF` de una matriz con NaN salía finita (las inversas no caían a LU), el pivote no finito del LU con bucles pasaba,
`spectral_decomposition` no propagaba un NaN, `.approx.` daba `NaN == NaN`. Ningún build soportado usa esas banderas,
pero un usuario puede compilar la biblioteca con ellas.
**Decisión:** `fp_is_nan` y `fp_is_finite` (`muscle_math_fp`, elementales, también en el dispositivo) prueban los bits;
se usan sólo donde hace falta y una vez por llamada: `NORM_INF` (la suma de las sumas de fila, en línea) y
`NORM_INF_FINITE` sin la prueba para los usos internos cuya entrada ya es finita (los κ de las inversas y de
`lu_solve`; con nvfortran la prueba por `transfer` cuesta ~3.5 ns), la suma de los |pivotes|·2⁻⁸ del LU con bucles, el
caso n = 1 de `lu_solve`, la entrada de `spectral_decomposition` y `.approx.` de las familias y de `iden`. M33INV y
M44INV aceptan la adjunta sólo con `0.5 <= κ` (κ ≥ 1 siempre; 0 si el determinante desbordó y la prueba `<= huge` se
borró). En el LU desenrollado no se agrega prueba por bits: `OK_FLAG` por `merge` ya da `.false.` con un NaN, y una
prueba bajaba LU6SOLVE/M66INV de SIMD16 a SIMD8 en la GPU Intel.
**Verificado** (rama de prueba): 18 de 19 peldaños de banderas en verde (antes fallaban gfortran `-Ofast`, ifx
`fast=2` y nvfortran sin `-Kieee`); CPU con IEEE sin cambio (medias 0.99–1.01); GPU Intel con las mismas instrucciones
salvo M33INV (+1.4 %) y `spectral_decomposition` (+0.6 %), sin spill nuevo. Sin cambio de resultados con IEEE.
**Enmienda (decisión del usuario 2026-12-02):** con ifx `Release` (biblioteca con el modelo rápido, D-042) el KAPPA
de las inversas LU, que usa `NORM_INF_FINITE`, difiere ~1 ulp de `COND_INF` (`NORM_INF`): el test
`math_inverses` los compara dentro de 8 ulp en vez de bit a bit, como `NORM_INF` frente a `maxval(sum(...))`.

## D-059 — Tolerancia del pivote en los cuerpos LU (2026-12-01)

**Estado:** Aceptada (decisión del usuario 2026-11-27 en la rama de prueba `perf/tensors-compilers`, punto 6; llevada a
dev el 2026-12-01).
**Contexto:** las inversas LU y `LU<n>SOLVE` declaraban singular sólo un pivote exactamente cero. Una matriz de rango
deficiente casi nunca da un cero exacto en punto flotante: `[[1,2],[3,6]]` da un pivote de ~ε con una contracción FMA
(nvfortran siempre, ifx `-xHost`), con κ ≈ 4e8 en sp, y `[[1,1],[1,1+ε]]` pasaba como regular sin ningún dígito
correcto. En la GPU Intel, con el criterio viejo la GPU y la CPU discrepaban en 158 casos 3×3 casi singulares (cero
exacto de un lado y residuo del otro).
**Decisión:** singular si |pivote| <= N·ε·s, con s el mayor |a_ij| de la fila original que llegó a ser pivote (las escalas
se calculan desde A antes de llenar la matriz de trabajo y se intercambian con las filas), o si el pivote no es finito.
Es invariante ante el escalado de filas. Las adjuntas 3×3/4×4 caen al LU como antes.
**Costo** (medido en la rama de prueba): CPU, 3×3 sin cambio, LU 6×6 desenrollada +7–11 % con ifx y nvfortran (gfortran
igual), `LU2..7SOLVE` +15–30 % con nvfortran; GPU Intel con las escalas calculadas desde A (calcularlas desde la matriz de
trabajo subía LU6SOLVE de 67 a 119 GRF): LU6SOLVE 909 instrucciones / 70 GRF, M66INV 1403 / 73, sin memoria privada ni
spill. El código algo mayor deja el kernel de `cp_yld2004_swift` del lado malo del umbral de recorte de IGC (2.3 veces más
lento; con `IGC_ControlKernelTotalSize=0` igual que antes, PROBLEMAS y `pages/integration.md`).
**Tests:** `test_muscle_math_inverses.fypp`, `test_pivot_tolerance`: singular a precisión de trabajo y regular con filas
de 2⁻⁴⁰ a 2⁴⁰, con todas las inversas (fallan las dos sin la tolerancia o con una escala única).

## D-060 — El desviador `.dev.` desde las diferencias de las componentes normales, con `*(1/3)` (2026-12-01)

**Estado:** Aceptada (decisiones del usuario 2026-11-29, propuesta suya, y 2026-12-01, en la rama de prueba
`perf/tensors-compilers`, puntos 24.6 y 29).
**Contexto:** `.dev.` calculaba hydro = tr/3 y a_ii − hydro. Con banderas rápidas `/3` pasa a `*(1/3)` y el desviador
de p I sale ~1e-16 p, no 0: von Mises veía una tensión equivalente diminuta no nula con dirección de ruido O(1), y con
gfortran `-Ofast` el Newton de Perzyna (`pz_vm_bilinear` sp) se estancaba en un residuo hidrostático (la traza del
gradiente no era 0). El redondeo además era relativo a la traza, no al desviador.
**Decisión:** con d12 = a11 − a22, d23 = a22 − a33, d31 = a33 − a11, las normales son (d12 − d31, d23 − d12,
d31 − d23)·(1/3), en 2osym y 2o, todas las dimensiones y kinds: la presión se cancela antes de redondear (p I da 0 exacto
con cualquier bandera) y el redondeo es relativo al desviador. Se escriben en un solo almacenamiento de sección: con tres
escalares ifx `-ipo` perdía uno (la familia de D-057, PROBLEMAS). `*(1/3)` en vez de `/3` es el producto que ifx (también
con su modelo por defecto) y las banderas rápidas generan de todos modos: gfortran, ifx y nvfortran dan los mismos bits.
**Efecto:** con `/3` IEEE (gfortran, nvfortran) cambia 1 ulp en ~½ de las componentes normales; con ifx nada. Tiempo
(7 rondas, un núcleo): `.dev.` sola 0.60–0.85 con gfortran (`-O3` y LTO), los demás 0.95–1.05; leyes y materiales ±5 %
y ±2 %. GPU Intel: menos GRF en von Mises y menos spill en 5 materiales. Escalera de banderas: gfortran `-Ofast` deja
de fallar en Perzyna; los demás peldaños igual.

## D-061 — Derivadas de NNL y Rusinek-Klepaczko consistentes con los recortes de su tensión de fluencia; dirección de Newton propia (2026-12-01)

**Estado:** Aceptada (decisiones del usuario 2026-11-30 y 2026-12-01 en la rama de prueba `perf/tensors-compilers`,
puntos 27 y 28). Reemplaza las partes de NNL y RK de D-017.7 y cierra la diferencia entre tangente analítica y numérica de
D-018.10d para las dos leyes.
**Contexto:** las derivadas ignoraban los recortes de `flow_stress`. NNL: piso de ep en 1e-10 en la función y 1e-7 en las
derivadas (la derivada salía 6 a 165 veces menor que la diferencia finita para ep entre los dos), sin los pisos de los
logaritmos, a través del tope X ≤ 0.999 y del piso `eps_base`, y sin el término de X^(1/q) para X ≤ 1e-10. RK: sin
∂σ/∂εp y con el término de n aunque n esté recortado a 0 (20 a 52 veces la diferencia finita). Newton era lento: el punto
7 del test target de `tm_nnl_vm` llegaba a 200 iteraciones (también en la CPU), RK hasta 27 en sp y 84 en dp, y en la RTX
un redondeo distinto bastaba para que `tm_nnl_vm` no convergiera.
**Decisión:** (1) las derivadas parciales (`dflow_dep`, `dflow_depd`, `dstress_dep`) son las de la función recortada:
sobre un recorte la cantidad recortada es constante; en el borde exacto, la rama recortada (las mismas comparaciones que
`flow_stress`); NNL: el término de X^(1/q) para todo X > 0; RK: ∂σ/∂εp incluida, el umbral de σ* en `> 0` (el de la
función). (2) `vp_newton_dstress_dep` propia (`VISCOPLASTIC_NEWTON` de `muscle_meta.py`), porque Newton parte de un punto
donde la función recortada es plana y con la derivada exacta no avanza (NNL: ep = 0; RK: tasa 0, NaN en los 24 puntos):
NNL, la derivada por la derecha en el piso de ep; RK, la de la tasa con piso `epmin` (como el piso de tasa de JC,
D-018.19b). La tangente consistente usa las derivadas exactas. Alternativas descartadas: corregir sólo el término que
frena a Newton (la tangente seguiría lejos de la numérica); para RK, la regularización original de la tasa o `epmin` sólo
con tasa ≤ 0 (las mismas iteraciones; la primera puede llevar un iterado sobre `epdmax`, donde la función es NaN).
**Efecto:** iteraciones del test target NNL 6–11 y RK 5–10 (antes hasta 200 y 84); tangente analítica = numérica (NNL
~1e-9 frente a 3.5e-4, RK ≤ 1.4e-8 frente a 8.7e-2); el smoke test vuelve a exigir la convergencia de NNL (×40 y ×150);
el test de secuencia de `closest_point_time` sin tolerancias ni topes especiales para NNL y RK; 2 registros de referencia
del caso 6 (NNL) actualizados. Tests: formas cerradas en cada recorte y en sus bordes exactos más diferencias centrales en
dp (`test_muscle_vp_laws_limits.fypp`); mutaciones de las líneas nuevas (NNL 80/86, las 6 sobrevivientes inalcanzables;
RK 52/52); en una grilla densa de RK, 0 de 72963 puntos fuera; revisión independiente de las dos.

## D-062 — Tensión equivalente de von Mises desde las diferencias de las tensiones normales (2026-12-01)

**Estado:** Aceptada (decisión del usuario 2026-11-28 en la rama de prueba `perf/tensors-compilers`, punto 22.3; llevada a
dev el 2026-12-01).
**Decisión:** `yield_stress_eq_vonmises_3D` calcula
σ_eq = [½((σ11−σ22)² + (σ22−σ33)² + (σ33−σ11)²) + 3(σ12² + σ23² + σ13²)]^½ en lugar de (3/2 s:s)^½ con s = `.dev.` σ.
**Motivo:** 0 exacto para una tensión hidrostática con cualquier bandera (el motivo original, que D-060 también resuelve
en `.dev.`), más preciso bajo una presión grande y sin llamar a `.dev.` ni a `.ddot.` de otros módulos: `stress_eq`
sp 8.2→6.0 ns con gfortran, 15.3→1.9 con ifx, 25.7→9.0 con nvfortran; dp 25.3→11.0, 16.5→1.8, 36.0→13.3; las derivadas
0.4–1.0 veces el tiempo anterior. GPU Intel: 1–2 % menos instrucciones, mismo SIMD, sin spill. Cambia el redondeo de σ_eq
(~1 ulp).
**Orden:** se aplica después de D-061: con las derivadas viejas de NNL, ese ulp bastaba para que `tm_nnl_vm` no
convergiera en la RTX 5060 (punto 7 del test target al borde de 200 iteraciones).

## D-063 — Potencias de la ley VA sin la ruta lenta de un resultado que se va a cero (2026-12-01)

**Estado:** Aceptada (decisión del usuario 2026-11-27 en la rama de prueba `perf/tensors-compilers`, punto 18, variante
4; llevada a dev el 2026-12-01).
**Contexto:** con m = 0.0377 (1/m ≈ 26.5) y tasas cuasiestáticas, `epd**(1/m)` en sp da ~1e-106 → 0, y la potencia de
precisión simple de ifx (libimf) tarda ~20 veces lo normal cuando su resultado se va a cero: `vp_dstress_dep` (4
potencias, 2 a cero) 117 ns con ifx frente a 13.6 con gfortran.
**Decisión:** `vp_va_pow` calcula x^e salvo cuando el exponente binario de x (de sus bits) asegura que el resultado está
bajo la mitad del menor subnormal: entonces 0, el mismo resultado, sin evaluar la potencia; sin rama (`merge(1, x,
zero)**e`), porque ifx con su modelo rápido evalúa la potencia en las dos ramas de un `if`. `vp_dstress_dep` usa 2
potencias en vez de 4 (ep^(n−1) = ep^n/ep, x^(1/m−1) = x^(1/m)/x, bases > 0 por sus pisos).
**Efecto:** `dstress_dep` sp 13.6→6.5 ns gfortran, 117→10.5 ifx, 24.5→14.0 nvfortran; dp 29.4→17.0, 29.5→22.6, 32.9→21.0.
Cambia el redondeo (~1 ulp): contra precisión cuádruple (ep 1e-6..1, epd 1e-12..10) sp 5.46 → 5.61 ulp, dp 19.10 → 19.18.
GPU Intel: `dstress_dep` −59 % de instrucciones, mismo SIMD, sin spill. Sin test propio: la rama nueva sólo cambia un
resultado bajo el rango subnormal, invisible en la tensión y sus derivadas; lo cubren los tests de la familia.
**Enmienda (decisiones del usuario 2026-12-02, revisión de la entrega 2):** f y df del factor de tasa salen de una
sola rutina privada (`vp_va_rate_terms`) que usan `flow_stress`, `dflow_dep`, `dflow_depd` y `dstress_dep`: una sola
potencia, df = (B1/m) x^(1/m)/x, también en `dflow_depd` (antes su propia potencia x^(1/m−1)); ~1 ulp, y donde
x^(1/m) es subnormal el cociente conserva menos bits (contribución despreciable a la tensión). Test de la potencia a
través de su desborde a cero sin hacerla pública (`vp_limits`: σ = 1 + B1 ε̇^(1/m) con B1 = 2^120 sp, 2^1000 dp, m =
0.0377): detecta un umbral corrido hacia resultados mayores o la rama del cero quitada; un umbral más conservador sólo
cambia la velocidad, y uno corrido a menos de ~2^-146 en sp cae bajo lo que la tensión puede mostrar.
