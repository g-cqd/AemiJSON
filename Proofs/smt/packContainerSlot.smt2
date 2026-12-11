; id: packContainerSlot
; claim: formal contract and trap-freedom proof for Slot.packContainerSlot(_:count:next:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |tag| (_ BitVec 64))
(declare-const |count| (_ BitVec 64))
(declare-const |next| (_ BitVec 64))

; obligation: packContainerSlot_non_vacuity (preconditions of `Slot.packContainerSlot(_:count:next:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvule |tag| (_ bv15 64)) (bvule |count| (_ bv268435455 64)) (bvule |next| (_ bv4294967295 64))))
(check-sat)
(pop)

; obligation: packContainerSlot_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and (and (bvule |tag| (_ bv15 64)) (bvule |count| (_ bv268435455 64)) (bvule |next| (_ bv4294967295 64))) (not (bvult (_ bv60 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: packContainerSlot_trap-freedom_2 (shift amount is within 0..<64)
(push)
(assert (and (and (bvule |tag| (_ bv15 64)) (bvule |count| (_ bv268435455 64)) (bvule |next| (_ bv4294967295 64))) (not (bvult (_ bv32 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: packContainerSlot_ensures_1 (postcondition `(result >> 60) == tag` holds on all exit paths)
(push)
(assert (and (and (bvule |tag| (_ bv15 64)) (bvule |count| (_ bv268435455 64)) (bvule |next| (_ bv4294967295 64))) (not (= (bvlshr (bvor (bvor (bvshl |tag| (_ bv60 64)) (bvshl (bvand |count| (_ bv268435455 64)) (_ bv32 64))) (bvand |next| (_ bv4294967295 64))) (_ bv60 64)) |tag|))))
(check-sat)
(pop)

; obligation: packContainerSlot_ensures_2 (postcondition `(result & 0xFFFF_FFFF) == next` holds on all exit paths)
(push)
(assert (and (and (bvule |tag| (_ bv15 64)) (bvule |count| (_ bv268435455 64)) (bvule |next| (_ bv4294967295 64))) (not (= (bvand (bvor (bvor (bvshl |tag| (_ bv60 64)) (bvshl (bvand |count| (_ bv268435455 64)) (_ bv32 64))) (bvand |next| (_ bv4294967295 64))) (_ bv4294967295 64)) |next|))))
(check-sat)
(pop)

; obligation: packContainerSlot_ensures_3 (postcondition `((result >> 32) & 0x0FFF_FFFF) == count` holds on all exit paths)
(push)
(assert (and (and (bvule |tag| (_ bv15 64)) (bvule |count| (_ bv268435455 64)) (bvule |next| (_ bv4294967295 64))) (not (= (bvand (bvlshr (bvor (bvor (bvshl |tag| (_ bv60 64)) (bvshl (bvand |count| (_ bv268435455 64)) (_ bv32 64))) (bvand |next| (_ bv4294967295 64))) (_ bv32 64)) (_ bv268435455 64)) |count|))))
(check-sat)
(pop)
