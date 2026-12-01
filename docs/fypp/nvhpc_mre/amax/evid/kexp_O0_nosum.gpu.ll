define   void @min_k_kexp_(i8* noalias %sym_t_321_i8_p, i8* noalias %sym_e_322_i8_p) nounwind !dbg !14 {
_BB_VB0:
    %lsym2__1_0 = alloca float
    %lsym4__1_0 = alloca [6 x float]
    %lsym24__1_0 = alloca i64
    %lsym25__1_0 = alloca i64
    %sym_t_321 = bitcast i8* %sym_t_321_i8_p to float*
    %sym_e_322 = bitcast i8* %sym_e_322_i8_p to i32*
    %sym_t_321_p0 = alloca float*
    store float* %sym_t_321, float** %sym_t_321_p0 
    %sym_e_322_p0 = alloca i32*
    store i32* %sym_e_322, i32** %sym_e_322_p0 
    br label %_BB_1
_BB_1:

    br label %_BB_2
_BB_2:
    br label %_BB_3
_BB_3:
    br label %_BB_5
_BB_5:
    br label %_BB_14
_BB_14:
    br label %_BB_15
_BB_15:

    store i64 0, i64* %lsym24__1_0 , align 8, !dbg !18
    br label %_BB_21, !dbg !18
_BB_21:
    %li14_0_0 = bitcast float** %sym_t_321_p0 to i8**, !dbg !18
    %li14 = load i8*, i8** %li14_0_0, !dbg !18

    %li19 = load i64, i64* %lsym24__1_0, !dbg !18
    %li20 = add nsw  i64 1, %li19, !dbg !18


    %li83 = add nsw  i64 %li20, -1, !dbg !18
    %li84 = mul nsw  i64 %li83, 4, !dbg !18
    %li85 = getelementptr i8, i8* %li14, i64 %li84, !dbg !18
    %li24_t0 = bitcast i8* %li85 to float*, !dbg !18
    %li24 = load float, float* %li24_t0, !dbg !18
    %li25 = bitcast [6 x float]* %lsym4__1_0 to i8*, !dbg !18

    %li31 = load i64, i64* %lsym24__1_0, !dbg !18
    %li32 = add nsw  i64 1, %li31, !dbg !18


    %li79 = add nsw  i64 %li32, -1, !dbg !18
    %li80 = mul nsw  i64 %li79, 4, !dbg !18
    %li81 = getelementptr i8, i8* %li25, i64 %li80, !dbg !18
    %li36_t0 = bitcast i8* %li81 to float*, !dbg !18
    store float %li24, float* %li36_t0 , !dbg !18

    %li7 = load i64, i64* %lsym24__1_0, !dbg !18
    %li8 = add   i64 1, %li7, !dbg !18
    store i64 %li8, i64* %lsym24__1_0 , align 8, !dbg !18
    %li10 = load i64, i64* %lsym24__1_0, !dbg !18

    %li12_0 = icmp slt i64 %li10, 6, !dbg !18
    %li12 = zext    i1 %li12_0 to i32, !dbg !18
    %li13_0 = icmp ne i32 %li12, 0, !dbg !18
    br i1 %li13_0, label %_BB_21, label %_BBFT_13, !dbg !18
_BBFT_13:
    br label %_BB_25, !dbg !18
_BB_25:
    br label %_BB_28, !dbg !18
_BB_28:

    store i64 0, i64* %lsym25__1_0 , align 8, !dbg !19
    br label %_BB_34, !dbg !19
_BB_34:

    %li44 = load i64, i64* %lsym25__1_0, !dbg !19
    %li45 = add   i64 1, %li44, !dbg !19
    store i64 %li45, i64* %lsym25__1_0 , align 8, !dbg !19
    %li47 = load i64, i64* %lsym25__1_0, !dbg !19

    %li49_0 = icmp slt i64 %li47, 6, !dbg !19
    %li49 = zext    i1 %li49_0 to i32, !dbg !19
    %li50_0 = icmp ne i32 %li49, 0, !dbg !19
    br i1 %li50_0, label %_BB_34, label %_BBFT_50, !dbg !19
_BBFT_50:
    br label %_BB_41, !dbg !19
_BB_41:

    %li70_0_0 = bitcast i32** %sym_e_322_p0 to i8**, !dbg !20
    %li70 = load i8*, i8** %li70_0_0, !dbg !20
    %li71_t0 = bitcast i8* %li70 to i32*, !dbg !20
    store i32 -1000, i32* %li71_t0 , !dbg !20

    %li74_bc = bitcast float* %lsym2__1_0 to i8*, !dbg !21
    %li74 = call i32 @min_fp_fexp_(i8* %li74_bc), !dbg !21
    %li75_0_0 = bitcast i32** %sym_e_322_p0 to i8**, !dbg !21
    %li75 = load i8*, i8** %li75_0_0, !dbg !21
    %li76_t0 = bitcast i8* %li75 to i32*, !dbg !21
    store i32 %li74, i32* %li76_t0 , !dbg !21
    br label %_BB_45, !dbg !21
_BB_45:
    ret void , !dbg !21
}
