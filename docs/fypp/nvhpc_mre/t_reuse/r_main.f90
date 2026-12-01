! SPDX-License-Identifier: GPL-3.0-or-later
! Checks happly against the same computation with plain arrays; prints the largest relative error over random inputs.
program r_main
    use r_types
    use r_law
    implicit none
    real(dp) :: L1(3,3), L2(3,3), c1(3), c2(3), err, yp(6), yq(6), zp(6), zq(6), ref(6), A(6,6)
    type(ten) :: x, r
    integer :: i, k
    err = 0
    do k = 1, 1000
        call random_number(L1); call random_number(L2); call random_number(c1); call random_number(c2)
        call random_number(x%vals)
        r = happly(L1, c1, L2, c2, x)
        call mat(L1, c1, A); yp = matmul(A, x%vals)
        call mat(L2, c2, A); yq = matmul(A, x%vals)
        zp = yp*yp + 1.0_dp; zq = 2.0_dp*yq - yq*yq
        call mat(L1, c1, A); ref = matmul(transpose(A), zp)
        call mat(L2, c2, A); ref = ref + matmul(transpose(A), zq)
        err = max(err, maxval(abs(r%vals - ref))/maxval(abs(ref)))
    end do
    print '(a, es10.2, a)', 'max relative error ', err, merge('  OK   ', '  WRONG', err < 1.0e-12_dp)
contains
    subroutine mat(L, c, A)
        real(dp), intent(in) :: L(3,3), c(3)
        real(dp), intent(out) :: A(6,6)
        A = 0; A(1:3,1:3) = L
        do i = 1, 3
            A(3+i,3+i) = c(i)
        end do
    end subroutine mat
end program r_main
