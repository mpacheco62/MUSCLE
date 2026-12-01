! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (a), part 1 for OpenACC (opt_min2.sh): min_fp.f90 with "acc routine seq" instead of "omp declare target".
module min_fp
    use, intrinsic :: iso_fortran_env, only : int32, real32
    implicit none
contains
    pure function fexp(x) result(e)
!$acc routine seq
        real(real32), intent(in) :: x
        integer :: e
        e = int(ibits(transfer(x, 0_int32), 23, 8)) - 126
    end function fexp
end module min_fp
