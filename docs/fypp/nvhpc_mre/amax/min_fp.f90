! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (a), part 1 (own file, compiled apart): binary exponent of a real32 from its bits.
module min_fp
    use, intrinsic :: iso_fortran_env, only : int32, real32
    implicit none
contains
    pure function fexp(x) result(e)
!$omp declare target
        real(real32), intent(in) :: x
        integer :: e
        e = int(ibits(transfer(x, 0_int32), 23, 8)) - 126
    end function fexp
end module min_fp
