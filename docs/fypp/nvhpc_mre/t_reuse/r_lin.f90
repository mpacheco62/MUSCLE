! SPDX-License-Identifier: GPL-3.0-or-later
! The linear transform y = L : x and its pull-back r = L^T : x (normal block 3x3, shears scaled), as yield_anisotropic.
module r_lin
    use r_types
    implicit none
contains
    pure function npull(L, a, b, c) result(n)
        real(dp), intent(in) :: L(3,3), a, b, c
        real(dp) :: n(3)
        n(1) = L(1,1)*a + L(2,1)*b + L(3,1)*c
        n(2) = L(1,2)*a + L(2,2)*b + L(3,2)*c
        n(3) = L(1,3)*a + L(2,3)*b + L(3,3)*c
    end function npull
    pure function pull(L, c, x) result(r)
        real(dp), intent(in) :: L(3,3), c(3)
        type(ten), intent(in) :: x
        type(ten) :: r
        real(dp) :: n(3)
        n = npull(L, x%vals(1), x%vals(2), x%vals(3))
        r%vals(1) = n(1); r%vals(2) = n(2); r%vals(3) = n(3)
        r%vals(4) = c(1)*x%vals(4); r%vals(5) = c(2)*x%vals(5); r%vals(6) = c(3)*x%vals(6)
    end function pull
    pure function lin(L, c, x) result(r)
        real(dp), intent(in) :: L(3,3), c(3)
        type(ten), intent(in) :: x
        type(ten) :: r
        r%vals(1) = L(1,1)*x%vals(1) + L(1,2)*x%vals(2) + L(1,3)*x%vals(3)
        r%vals(2) = L(2,1)*x%vals(1) + L(2,2)*x%vals(2) + L(2,3)*x%vals(3)
        r%vals(3) = L(3,1)*x%vals(1) + L(3,2)*x%vals(2) + L(3,3)*x%vals(3)
        r%vals(4) = c(1)*x%vals(4); r%vals(5) = c(2)*x%vals(5); r%vals(6) = c(3)*x%vals(6)
    end function lin
end module r_lin
