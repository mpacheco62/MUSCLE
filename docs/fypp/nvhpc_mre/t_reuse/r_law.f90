! SPDX-License-Identifier: GPL-3.0-or-later
! The pattern of yield_hess_apply_yld2004p_3D: t reused for the two transforms and the two pull-backs. VARIANT selects
! the end: 0 original (t reused), 1 a second temporary tq for zq (the fix kept), 2 temporaries for the pull-back results.
module r_law
    use r_types
    use r_lin
    implicit none
contains
    pure function happly(L1, c1, L2, c2, x) result(res)
        real(dp), intent(in) :: L1(3,3), c1(3), L2(3,3), c2(3)
        type(ten), intent(in) :: x
        type(ten) :: res
        type(ten) :: t, tq, rp, rq
        real(dp) :: yp(6), yq(6), zp(6), zq(6)
        t = lin(L1, c1, x)
        yp = t%vals
        t = lin(L2, c2, x)
        yq = t%vals
        zp = yp*yp + 1.0_dp
        zq = 2.0_dp*yq - yq*yq
#if VARIANT == 0
        t%vals = zp
        res = pull(L1, c1, t)
        t%vals = zq
        res = res + pull(L2, c2, t)
#elif VARIANT == 1
        t%vals = zp
        tq%vals = zq
        res = pull(L1, c1, t)
        res = res + pull(L2, c2, tq)
#else
        t%vals = zp
        tq%vals = zq
        rp = pull(L1, c1, t)
        rq = pull(L2, c2, tq)
        res%vals = rp%vals + rq%vals
#endif
    end function happly
end module r_law
