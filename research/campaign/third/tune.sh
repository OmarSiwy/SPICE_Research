#!/bin/bash
# On a runner, in research/testbed: the tuning circuits of REPORT.md (tune.sh tuning "<setting>" ...), or the judged ones (tune.sh judge ...).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); export TESTBED_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}; what=$1; shift
make -s -j4
case $what in
tuning)
  python3 ../campaign/evaluations/own.py make unseen > /tmp/own.log 2>&1 || { tail -5 /tmp/own.log; exit 1; }
  cases=ring_100,logic_100,sram_100,sampler_100,logic_1k,sram_1k,logic_1k_rc,mesh_600,tran_chain_100,tran_post_200,u_sram_500,u_ring_600,u_logic_1v0,u_ring_0v7,u_mixed_chain,u_feedback_chain,u_wired_mesh,u_logic_wires,u_logic_2k ;;
small)
  cases=opamp_loop,opamp_open,chain_analog,sleeper,latch,crossing,snap,crowd,pulse_train,ring_1k,logic_1k_t50,sampler_1k_t50,tran_post_200_shuffled ;;
fresh)
  python3 "$here/new.py" make > /tmp/new.log 2>&1 || { tail -5 /tmp/new.log; exit 1; }
  python3 ../campaign/matrix/unseen2.py make > /tmp/unseen2.log 2>&1 || { tail -5 /tmp/unseen2.log; exit 1; }
  cases=w_ring_0v9,w_ring_wires,w_logic_2k,w_logic_wires_1v0,w_sram_1v1,w_mixed_chain,w_feedback_chain,w_wired_mesh,v_ring_0v6,v_ring_0v8,v_ring_long,v_logic_0v8,v_logic_1v2,v_sram_0v8,v_mixed_chain,v_feedback_chain,v_wired_mesh,v_logic_wires,v_ring_wires,v_logic_5k ;;
large)
  bash ../campaign/combined/prepare.sh layouts in_use in_use_fine
  cases=digital_pll_use,caravel_clocking_use,logic_10k,sram_10k,ring_10k,tran_chain_10k,tran_post_2k,digital_pll,caravel_clocking ;;
esac
python3 "$here/compare.py" "$cases" "$@"
[ "$what" = tuning ] || python3 "$here/rings.py" "$cases" "$1"
