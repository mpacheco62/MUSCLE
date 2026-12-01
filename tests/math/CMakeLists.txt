# Finite differences of tests/common/muscle_fd.fypp on functions with known derivatives
add_muscle_fypp_test(math_fd_known_functions test_muscle_fd_known_functions.fypp)
# Small dense inverses (muscle_math_inverses) and QUIET_NAN (muscle_math_fp), sp and dp
add_muscle_fypp_test(math_inverses test_muscle_math_inverses.fypp WITHOUT_DP)
# Small fixed-size LU solvers for kernels (muscle_math_lu_solve), sp and dp
add_muscle_fypp_test(math_lu_solve test_muscle_math_lu_solve.fypp)
# Finite-difference macros of tests/common/muscle_fd.fypp (a dependency of every test, tests/CMakeLists.txt)
# against analytical derivatives
add_muscle_fypp_test(math_fd_macros test_muscle_fd_macros.fypp)

# Minimal reference test (plan R): the results whose mutations no unit test detects (eigenvals with the
# middle eigenvalue near the mean, the eigenvectors chosen at exact ties), within the algebra tolerance
# (D-021) against tests/reference/math/math_reference_dp.txt (regenerate.sh there)
if(MUSCLE_TESTS_DP)
    add_muscle_test(math_reference test_muscle_math_reference.f90)
    muscle_reference_test(math-math_reference)
endif()

# Spectral routines (eigenvals, spectral_decomposition, eigenvalue derivatives, spectral
# gradient/Hessian) in sp and dp at stress scales 1e-3..2.1e5 with distinct, nearly repeated and
# repeated eigenvalues, against independent dp references (D-016.6)
add_muscle_fypp_test(math_spectral_kinds test_muscle_math_spectral_derivs_kinds.fypp WITHOUT_DP)
# eigenvals with exactly repeated (largest or smallest), triple and nearly repeated roots, exact
# references
add_muscle_fypp_test(math_eigen_eigenvals test_muscle_math_eigen_eigenvals.fypp WITHOUT_DP)
# Special cases of the spectral routines with closed-form references: eigenvals with the middle root
# at the mean (exact), the branches of spectral_decomposition (exactly repeated pairs, ties, diagonal
# tensors), spectral_hessian of tr(S^4)/4 + det(S) with distinct, double and triple roots, and
# spectral_hessian against its documented formula for arbitrary phi_a, phi_ab
add_muscle_fypp_test(math_spectral_cases test_muscle_math_spectral_derivs_cases.fypp WITHOUT_DP)
set(fpe_tests test_math_spectral_kinds test_math_eigen_eigenvals test_math_spectral_cases)
# Both need real128 (MUSCLE_HAS_REAL128, cmake/MuscleCompiler.cmake):
# - eigenprojections / eigenvals_refined (on spectral_decomposition, D-032) against a quad precision truth
#   (known eigenvalues and rotation): eigenvalues, each projection within eps/gap, sums and orthogonality;
# - polar_rotation (F = R0 Q diag(s) Q^T, quad truth) and log_divided_difference (quad formula, both sides of the
#   switch to its series), every kind
if(MUSCLE_HAS_REAL128)
    add_muscle_fypp_test(math_eigen_projections test_muscle_math_eigen_projections.fypp WITHOUT_DP)
    add_muscle_fypp_test(math_matrix_functions test_muscle_math_matrix_functions.fypp WITHOUT_DP)
    list(APPEND fpe_tests test_math_eigen_projections test_math_matrix_functions)
endif()
# Abort on a division by zero, overflow or invalid operation in the library: the traps are set by the options of
# the main program (muscle_fpe_traps, cmake/MuscleCompiler.cmake)
muscle_fpe_traps(${fpe_tests})
# Math kernel routines (eigenvals, spectral_decomposition, dEigenvalues_dTensor, FD_GRAD, LU6SOLVE)
# called from a pure point procedure inside an OpenMP target region, sp and dp, bit for bit
# against the CPU call
add_muscle_fypp_test(math_kernels_target test_muscle_math_target.fypp WITHOUT_DP)
muscle_target_test_options(test_math_kernels_target)
# The inverses (adjugate and LU paths, singular, NaN and overflowing determinant) in a target region against the CPU, one
# test per kind (a device without FP64 leaves dp out, tools/gpu_skip_tests.sh)
add_muscle_fypp_target_tests(math_target test_muscle_math_inverses_target.fypp inverses)
