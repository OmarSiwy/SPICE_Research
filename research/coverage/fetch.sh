#!/usr/bin/env bash
# Fetches the circuits that are not ours to store, each set into a folder of its own under $COVERAGE/fetched, and checks
# them against fetched.sha256 (written the first time: `fetch.sh record`). They are read as data by fetched.py; nothing in them is run.
#   circuitsim90  the MCNC set of the CircuitSim90 workshop, as Sandia's Xyce_Regression keeps it (GPL-3 collection of
#                 older public circuits), at a fixed commit
#   ibmpg         IBM's power grid benchmarks (Nassif, ASPDAC 2008); their page names no licence
# The IBM server leaves an intermediate certificate out: it is taken from its issuer and checked against the system's roots.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=${COVERAGE:-/home/omare/Documents/Projects/Ongoing/spice-work/coverage}/fetched
commit=480cd7ace5a50ca242fcfa73a3ca3a54c008ff40
xyce=https://raw.githubusercontent.com/Xyce/Xyce_Regression/$commit/Netlists
get() { [ -s "$2" ] || { curl -sfL -m 580 "${@:3}" -o "$2.part" "$1" && mv "$2.part" "$2"; }; }

mkdir -p "$root/circuitsim90" "$root/ibmpg"
cd "$root/circuitsim90"
for f in BJT/vreg MOS2/{ab_opamp,ab_integ,cram,e1480,g1310,gm6,hussamp,mosrect,mux8,nand,pump,ring,schmitfast,slowlatch,toronto} \
    MOS2_LARGE/{add20,add32,chip2,dac,mem_plus,pc_frame,pchip,ram2k,smult20,sqrt,sram,voter} MOS3/{arom,jge,todd3,rich3,gm17}; do
  get "$xyce/CircuitSim90/$f.cir" "$(basename "$f").cir"
done
for f in RCA/rca OPAMPAL/opampal LATCH/latch; do get "$xyce/MCNC_BJT_$f.cir" "mcnc_$(basename "$f").cir"; done
get "$xyce/MCNC_BJT_SCHMITECL/schmitecl.cir_NORUN" schmitecl.cir

cd "$root/ibmpg"
if [ ! -s bundle.pem ]; then
  curl -sf -m 30 -o mid.der http://cert.ssl.com/SSL.com-TLS-I-RSA-R1.cer
  openssl x509 -inform der -in mid.der -out mid.pem
  roots=${SSL_CERT_FILE:-/etc/ssl/certs/ca-certificates.crt}
  openssl verify -CAfile "$roots" mid.pem
  cat "$roots" mid.pem > bundle.pem
fi
for f in README.txt ibmpg2.spice.bz2 ibmpg2.solution.bz2 ibmpg6.spice.bz2 ibmpg6.solution.bz2 ibmpg1t.spice.bz2 ibmpg2t.spice.bz2 ibmpg4t.spice.bz2; do
  get "https://web.ece.ucsb.edu/~lip/PGBenchmarks/ibmpg/$f" "$f" --cacert bundle.pem || echo "not there: $f"
done
cd "$root"
if [ "${1:-}" = record ]; then sha256sum circuitsim90/*.cir ibmpg/*.bz2 > "$here/fetched.sha256"; else sha256sum --quiet -c "$here/fetched.sha256"; fi
