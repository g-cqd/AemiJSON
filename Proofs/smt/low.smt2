; id: low
; claim: formal contract and trap-freedom proof for Slot.low(_:)
; expect: unsat unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: low_trap-freedom_1 (checked conversion `Int64(s & 0xFFFF_FFFF)` is in range)
(push)
(assert (and true (not (and (bvsge ((_ zero_extend 1) (bvand |s| (_ bv4294967295 64))) ((_ sign_extend 1) #x8000000000000000)) (bvsle ((_ zero_extend 1) (bvand |s| (_ bv4294967295 64))) ((_ sign_extend 1) #x7fffffffffffffff))))))
(check-sat)
(pop)

; obligation: low_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and true (not (bvsge (bvand |s| (_ bv4294967295 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: low_ensures_2 (postcondition `result <= 4_294_967_295` holds on all exit paths)
(push)
(assert (and true (not (bvsle (bvand |s| (_ bv4294967295 64)) (_ bv4294967295 64)))))
(check-sat)
(pop)
