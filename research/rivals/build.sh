#!/usr/bin/env bash
# Builds the rivals for this processor under <out>, outside the repository: every source is untrusted and lies in a folder of its own.
# Usage: busy.sh bash research/rivals/build.sh <out> ngspice | ngspice47 | vacask | xyce | cuspice
# The steps below were run one by one in this form; the script as a whole has not been run through.
# Commits: ngspice 5314f238 (branch pre-master-48) and a80f6e3e, its tag ngspice-47 (as src/ngspice-47), VACASK bcba8f49 (0.4), OpenVAF-reloaded 1b6858d4, SuperLU_MT v4.1.0, Xyce 69b98784
# (7.12 in the making), Trilinos 16.1.0; nixpkgs' own Xyce 7.10.0 (serial, generic x86-64) is the one timed on one core.
# Clone each to <out>/src/<name> first (names below). Licences: ngspice BSD, VACASK AGPL-3, OpenVAF GPL-3, Xyce GPL-3: nothing of theirs is in this repository.
set -eu
out=$1 what=$2 native="-O3 -march=znver2"; mkdir -p "$out/build"
tools() { nix shell nixpkgs#{autoconf,automake,libtool,bison,flex,gcc,gnumake,gnum4,perl,tcl} -c "$@"; }
case $what in
ngspice) # flake.nix's flags for 45.2 but for OSDI, without which this commit does not compile
  (cd "$out/src/ngspice" && tools bash ./autogen.sh)
  for build in ng48:--disable-openmp ng48-omp:--enable-openmp; do
    mkdir -p "$out/build/${build%%:*}" && cd "$out/build/${build%%:*}"
    CFLAGS="$native -w" tools "$out/src/ngspice/configure" --prefix="$out/${build%%:*}" --disable-debug --without-x --with-readline=no --enable-klu --disable-xspice --disable-cider --enable-osdi "${build#*:}"
    tools make -j8 && tools make install
  done ;;
ngspice47) # release 47 with OSDI, for the FinFETs. Without XSPICE cktsopt.c names an option that only XSPICE declares: the serial build we time took that branch out as flake.nix does, the OpenMP one has XSPICE
  (cd "$out/src/ngspice-47" && tools bash ./autogen.sh)
  for build in ng47:--disable-openmp ng47-omp:--enable-openmp; do
    mkdir -p "$out/build/${build%%:*}" && cd "$out/build/${build%%:*}"
    CFLAGS="$native -w -std=gnu11" tools "$out/src/ngspice-47/configure" --prefix="$out/${build%%:*}" --disable-debug --without-x --with-readline=no --enable-klu --enable-xspice --disable-cider --enable-osdi "${build#*:}"
    tools make -j8 && tools make install
  done ;;
vacask) # Cogenda's two models are for non-commercial use (sources/LICENSE): they go before anything is built
  (cd "$out/src/VACASK" && rm -f devices/bsim3v3.va devices/bsim4v8.va sources/VA-BSIM*.zip && sed -i '/^ *"bsim[34]v[38]\.va"/d' devices/CMakeLists.txt)
  rm -rf "$out/src/OpenVAF/integration_tests/BSIM3" "$out/src/OpenVAF/integration_tests/BSIM4"
  (cd "$out/src/OpenVAF" && nix shell nixpkgs#llvmPackages_21.{llvm,clang,lld} nixpkgs#{cargo,rustc} -c cargo build --release --locked --features llvm21 --bin openvaf-r)
  nix develop nixpkgs#vacask -c bash -euc "
    cmake -S $out/src/superlu_mt -B $out/build/superlu -DTHREAD_API=OPENMP -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS='$native -fPIC -w' -Denable_tests=OFF -Denable_examples=OFF -Denable_internal_blaslib=OFF
    cmake --build $out/build/superlu -j8; mkdir -p $out/src/superlu_mt/lib; find $out/build/superlu -name 'libsuperlu_mt*.a' -exec cp {} $out/src/superlu_mt/lib/libsuperlu_mt_OPENMP.a ';'
    cmake -S $out/src/VACASK -B $out/build/vacask -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_FLAGS_RELEASE='$native -DNDEBUG' -DCMAKE_C_FLAGS_RELEASE='$native -DNDEBUG' -DOPENVAF_DIR=$out/src/OpenVAF/target/release \
      -DFLEX_INCLUDE_DIR=\$FLEX_INCLUDE -DTOMLPP_DIR=\$TOMLPP -DFFTW3_DIR=\$FFTW -DSuperluMT_DIR=$out/src/superlu_mt
    cmake --build $out/build/vacask -j12" ;;
xyce) # Trilinos by Xyce's own option files, with ShyLU-Basker; EpetraExt_AMD_CrsGraph.cpp needs <omp.h> included before its extern "C"
  nix develop nixpkgs#trilinos-mpi -c nix shell nixpkgs#{bison,flex} -c bash -euc "
    cmake -C $out/src/Xyce/cmake/trilinos/trilinos-MPI-base.cmake -S $out/src/Trilinos -B $out/build/trilinos -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_C_COMPILER=mpicc -DCMAKE_CXX_COMPILER=mpicxx \
      -DCMAKE_Fortran_COMPILER=mpif77 -DCMAKE_INSTALL_PREFIX=$out/trilinos -DCMAKE_CXX_FLAGS='$native -fPIC' -DCMAKE_C_FLAGS='$native -fPIC' -DCMAKE_Fortran_FLAGS='$native -fPIC' -DTrilinos_ENABLE_OpenMP=ON \
      -DKokkos_ENABLE_OPENMP=ON -DTrilinos_ENABLE_ShyLU_NodeBasker=ON -DAmesos2_ENABLE_ShyLU_NodeBasker=ON -DTrilinos_ENABLE_ROL=OFF
    cmake --build $out/build/trilinos -j16 --target install
    cmake -S $out/src/Xyce -B $out/build/xyce -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=mpicc -DCMAKE_CXX_COMPILER=mpicxx -DCMAKE_CXX_FLAGS_RELEASE='$native -DNDEBUG -w' -DTrilinos_ROOT=$out/trilinos \
      -DCMAKE_INSTALL_PREFIX=$out/xyce -DBUILD_SHARED_LIBS=ON -DCMAKE_INSTALL_RPATH=$out/trilinos/lib64 -DXyce_USE_FFTW=ON -DFLEX_INCLUDE_DIR=\$FLEX_INCLUDE
    cmake --build $out/build/xyce -j14 --target install" ;;
cuspice) # branch CUSPICE+5 of 2019: configure.ac's list of architectures replaced by sm_86, CUSPARSE's old csrmv by a kernel of our own (cusparse_v2.h, shim.cu), CUDA 13.5
  (cd "$out/src/cuspice" && tools bash ./autogen.sh); mkdir -p "$out/build/cuspice" && cd "$out/build/cuspice"
  CFLAGS="-O2 -march=znver2 -w -std=gnu11 -fcommon -Wno-error=implicit-function-declaration -Wno-error=int-conversion -Wno-error=incompatible-pointer-types" \
    tools "$out/src/cuspice/configure" --prefix="$out/cuspice" --disable-debug --without-x --with-readline=no --enable-cuspice --with-cuda="$CUDA" --disable-openmp
  tools make -j8 && tools make install ;;
esac
