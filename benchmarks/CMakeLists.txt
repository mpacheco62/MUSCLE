# Performance benchmarks of MUSCLE.
#
# They are NOT part of the test suite (not registered in CTest): they report timings instead of
# a pass/fail result. Enable them with -DMUSCLE_BUILD_BENCHMARKS=ON and build the target
# build_all_benchmarks. Use a Release build to obtain meaningful timings.

# A build without dp (D-047, a GPU without FP64) builds the benchmarks written for every kind (the small dense linear
# algebra on the CPU and on the device, the batch API on the device); those that run the dp instances by name
# (spectral, closest_point_scalability, kin_kernel) need dp and are left out
if("dp" IN_LIST MUSCLE_REAL_KINDS)
    set(_muscle_bench_dp ON)
else()
    set(_muscle_bench_dp OFF)
    message(STATUS "MUSCLE: no dp: benchmarks spectral, closest_point_scalability and kin_kernel not built")
endif()

find_package(OpenMP REQUIRED COMPONENTS Fortran)
add_custom_target(build_all_benchmarks)

function(add_muscle_benchmark NAME)
    set(EXE_NAME "bench_${NAME}")
    add_executable(${EXE_NAME} ${ARGN})
    target_link_libraries(${EXE_NAME} PRIVATE muscle OpenMP::OpenMP_Fortran
                          ${LAPACK_LIBRARIES} ${BLAS_LIBRARIES})
    target_include_directories(${EXE_NAME} PRIVATE ${CMAKE_BINARY_DIR}/modules/muscle)
    # The benchmark prints the build type of the library it is linked against
    set_target_properties(${EXE_NAME} PROPERTIES Fortran_PREPROCESS ON)
    target_compile_definitions(${EXE_NAME} PRIVATE MUSCLE_BUILD_TYPE="${CMAKE_BUILD_TYPE}")
    target_compile_options(${EXE_NAME} PRIVATE ${MUSCLE_OPT_BENCH})
    add_dependencies(build_all_benchmarks ${EXE_NAME})
endfunction()

# Plan C, phase F0 (docs/fypp/PLAN_ESPECTRAL.md): accuracy against a quad-precision truth and cost of the
# spectral decompositions of muscle_math_eigen and of the candidates of math/spectral_candidates.fypp
if(_muscle_bench_dp AND MUSCLE_HAS_REAL128)
    set(_bench_spectral)
    foreach(_src bench_spectral_candidates bench_spectral)
        _muscle_fypp_source("${CMAKE_CURRENT_SOURCE_DIR}/math/${_src}.fypp" _src_abs _src_rel)
        set(_out "${MUSCLE_BINARY_DIR}/fypp/benchmarks/math/${_src}.f90")
        _muscle_fypp_output_name(_out)
        _muscle_fypp_command("${_src_abs}" "${_out}" "FYPP ${_src_rel}"
                             DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/math/spectral_candidates.fypp")
        list(APPEND _bench_spectral "${_out}")
    endforeach()
    add_muscle_benchmark(spectral ${_bench_spectral})
    set_source_files_properties(${_bench_spectral} PROPERTIES Fortran_PREPROCESS ON)
endif()

# Batch API of materials of the test registry (tools/fypp/muscle_materials.py): not built with a user
# registry (-DMUSCLE_MATERIALS)
if(NOT MUSCLE_MATERIALS)
    if(_muscle_bench_dp)
        add_muscle_benchmark(closest_point_scalability solvers/bench_closest_point_scalability.f90)

        # Time per point of the point kernel of finite strain materials (plan C, F0: the spectral decompositions of
        # the kinematics), one thread
        _muscle_fypp_source("${CMAKE_CURRENT_SOURCE_DIR}/math/bench_kin_kernel.fypp" _kin_abs _kin_rel)
        set(_kin_out "${MUSCLE_BINARY_DIR}/fypp/benchmarks/math/bench_kin_kernel.f90")
        _muscle_fypp_output_name(_kin_out)
        _muscle_fypp_command("${_kin_abs}" "${_kin_out}" "FYPP ${_kin_rel}")
        add_muscle_benchmark(kin_kernel "${_kin_out}")
    endif()

    if(MUSCLE_HAS_REAL128)
        # Accuracy against a quad-precision truth and cost of the small dense inverses and lu_solve
        # (with the candidate algorithms of math/linalg_candidates.fypp, a module of its own)
        set(_bench_linalg)
        foreach(_src linalg_candidates bench_linalg)
            _muscle_fypp_source("${CMAKE_CURRENT_SOURCE_DIR}/math/${_src}.fypp" _src_abs _src_rel)
            set(_out "${MUSCLE_BINARY_DIR}/fypp/benchmarks/math/${_src}.f90")
            _muscle_fypp_output_name(_out)
            _muscle_fypp_command("${_src_abs}" "${_out}" "FYPP ${_src_rel}"
                                 DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/math/linalg_candidates.fypp")
            list(APPEND _bench_linalg "${_out}")
        endforeach()
        add_muscle_benchmark(linalg ${_bench_linalg})
        set_source_files_properties(${_bench_linalg} PROPERTIES Fortran_PREPROCESS ON)
    endif()

    # Batch of small dense inverses on the device (library vs the candidates of math/linalg_candidates.fypp), only
    # with an offload target (MUSCLE_GPU)
    if(MUSCLE_GPU_ENABLED)
        set(_bench_linalg_gpu)
        foreach(_src math/linalg_candidates gpu/bench_linalg_gpu)
            _muscle_fypp_source("${CMAKE_CURRENT_SOURCE_DIR}/${_src}.fypp" _src_abs _src_rel)
            get_filename_component(_name "${_src}" NAME)
            set(_out "${MUSCLE_BINARY_DIR}/fypp/benchmarks/gpu_linalg/${_name}.f90")
            _muscle_fypp_output_name(_out)
            _muscle_fypp_command("${_src_abs}" "${_out}" "FYPP ${_src_rel}"
                                 DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/math/linalg_candidates.fypp")
            list(APPEND _bench_linalg_gpu "${_out}")
        endforeach()
        set_source_files_properties(${_bench_linalg_gpu} PROPERTIES Fortran_PREPROCESS ON)
        add_muscle_benchmark(linalg_gpu ${_bench_linalg_gpu})
        # Its own module directory: bench_linalg (with real128) compiles the same module bench_linalg_candidates
        set_target_properties(bench_linalg_gpu PROPERTIES
                              Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/modules_linalg_gpu")
    endif()

    # Batch API GPU vs CPU (Phase 8, D-019): one executable bench_batch_gpu_<material>_<kind> per case of
    # gpu/bench_cases.py, so that each device image stays small. The template takes the sample inputs of
    # tests/materials/props_samples.py and the device tolerance of muscle_test_utils. They are programs
    # without modules of their own (no module directory per case, unlike the target tests).
    set(_bench_dir "${CMAKE_CURRENT_SOURCE_DIR}/gpu")
    execute_process(
        COMMAND ${CMAKE_COMMAND} -E env PYTHONDONTWRITEBYTECODE=1
                ${Python3_EXECUTABLE} "${_bench_dir}/bench_cases.py" "${MUSCLE_REAL_KINDS}"
        OUTPUT_VARIABLE _bench_cases
        RESULT_VARIABLE _bench_result
        OUTPUT_STRIP_TRAILING_WHITESPACE)
    if(NOT _bench_result EQUAL 0)
        message(FATAL_ERROR "MUSCLE: ${_bench_dir}/bench_cases.py failed")
    endif()
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_bench_dir}/bench_cases.py")
    _muscle_fypp_source("${_bench_dir}/bench_batch_gpu.fypp" _bench_abs _bench_rel)
    foreach(_case IN LISTS _bench_cases)
        set(_out "${MUSCLE_BINARY_DIR}/fypp/benchmarks/gpu/bench_batch_gpu_${_case}.f90")
        _muscle_fypp_output_name(_out)
        _muscle_fypp_command("${_bench_abs}" "${_out}" "FYPP ${_bench_rel} (${_case})"
                             FLAGS "-DBENCH_CASE='${_case}'"
                             DEPENDS "${_bench_dir}/bench_cases.py"
                                     "${BASE_TESTS_DIR}/materials/props_samples.py"
                                     "${BASE_TESTS_DIR}/materials/case_params.py")
        set_source_files_properties("${_out}" PROPERTIES Fortran_PREPROCESS ON)
        add_muscle_benchmark(batch_gpu_${_case} "${_out}")
        target_link_libraries(bench_batch_gpu_${_case} PRIVATE muscle_test_utils)
        if(MUSCLE_COMPILER STREQUAL "intel" AND NOT MUSCLE_GPU_ENABLED)
            # ifx: omp_target_alloc/memcpy only work in a program compiled with offload (D-039), as the target
            # tests; run the CPU build with OMP_TARGET_OFFLOAD=DISABLED (the host is then the only device)
            target_compile_options(bench_batch_gpu_${_case} PRIVATE ${MUSCLE_FLAGS_HOST_OFFLOAD})
            target_link_options(bench_batch_gpu_${_case} PRIVATE ${MUSCLE_FLAGS_HOST_OFFLOAD})
        endif()
    endforeach()
endif()
