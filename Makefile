.PHONY: preflight up down static verify
preflight: ; @scripts/preflight.sh
up:        ; @scripts/up.sh
down:      ; @scripts/down.sh
static:    ; @tests/static.sh
verify:    ; @test -n "$(LAB)" || (echo "usage: make verify LAB=NN"; exit 1); bash labs/$(LAB)-*/verify.sh
