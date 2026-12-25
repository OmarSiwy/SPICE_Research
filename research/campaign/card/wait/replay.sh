#!/bin/bash
# replay.sh <replay> <dump folder> <repeats> <percent,...> <image.ptx>...: the replay on a share of the processors, by an MPS daemon of its own, which it stops.
set -u; program=$1 dump=$2 repeats=$3 shares=$4; shift 4
export CUDA_VISIBLE_DEVICES=0 CUDA_MPS_PIPE_DIRECTORY=$(mktemp -d) CUDA_MPS_LOG_DIRECTORY=$(mktemp -d)
trap 'echo quit | nvidia-cuda-mps-control; rm -rf "$CUDA_MPS_PIPE_DIRECTORY" "$CUDA_MPS_LOG_DIRECTORY"' EXIT
nvidia-cuda-mps-control -d || exit 1
for share in ${shares//,/ }; do CUDA_MPS_ACTIVE_THREAD_PERCENTAGE=$share "$program" "$dump" "$repeats" "$@"; done
