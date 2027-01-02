# Everything this repository needs beyond itself: the toolchain, the profilers, the rival (ngspice 47 as the
# comparisons build it) and, in a shell of its own, CUDA. Written for NixOS, x86_64.
#
#   nix develop                     python3 with ziglang 0.17.1, perf, gcc, gh: AGENTS.md's commands work as written; `modal`
#                                   too, for the paid runs of PRIORITY.md, which start only with the owner present
#   nix develop .#gpu               the same and nvcc 13, for research/campaign/card (unfree, several GB)
#   nix develop -c spice-env <cmd>  the same where the scripts of research/ and of tools/desk expect to be:
#                                   /home/claude/work and /bin/bash exist. A mount namespace: same kernel, same clocks
#   nix build .#core-models -o core-models
#                                   VerA, the compiler of the production models, where build.zig looks for it (docs/MODEL_COMPILER.md);
#                                   `nix develop` has linked it there already. It alone compiles a deck's own modules (`.hdl`): VERA=./core-models
#   nix develop -c spice-setup      once: fills that workspace (the scripts of tools/desk, ngspice, the testbed's
#                                   transistor, every deck and layout, checked against cases.json and matrices.json)
#
# The workspace is $SPICE_WORK, by default spice-work/claude beside the clone.
{
  description = "The circuit core: toolchain, benchmarks and the ngspice builds it is judged against";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  # A commit of VerA's `main` behind its release 0.30.3: version 15 of the interface, judged text by text (docs/DECISIONS.md ML18, ML24,
  # ML25). With the nixpkgs of its own lock.
  inputs.vera.url = "github:Scouren/VerA/1875f488b4af690c4dd9fa17ab100bd8386911eb";

  outputs =
    { self, nixpkgs, vera }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      # Unfree is allowed for the card's shell alone.
      cuda = (import nixpkgs { inherit system; config.allowUnfree = true; }).cudaPackages;

      # The wheel CI installs, not nixpkgs' own build of 0.17.1: one compiler everywhere, so timings and hashes compare.
      ziglang = pkgs.python3Packages.buildPythonPackage {
        pname = "ziglang";
        version = "0.17.1";
        format = "wheel";
        src = pkgs.fetchurl {
          url = "https://files.pythonhosted.org/packages/59/e3/2a34676370a11c36b7cd04ffb2439c1089c0530cf4b01408c77cf7f8d9c3/ziglang-0.17.1-py3-none-manylinux_2_12_x86_64.manylinux2010_x86_64.musllinux_1_1_x86_64.whl";
          sha256 = "ea6cc5d87b033cf0aedfbc8f9549a908cae6c50ac31f1698188fa48a74524b54";
        };
        dontStrip = true;
      };
      python = pkgs.python3.withPackages (p: [ ziglang p.numpy p.scipy p.modal ]);
      # `zig` on the path is that same compiler.
      zig = pkgs.writeShellScriptBin "zig" ''exec ${python}/bin/python3 -m ziglang "$@"'';

      # A link to VerA's program, which `core-models` beside build.zig is to be.
      core-models = pkgs.runCommand "core-models" { } "ln -s ${pkgs.lib.getExe vera.packages.${system}.core} $out";

      # The rival, at the tag ngspice-47 with the flags of research/testbed/remote/setup.sh: serial (ng) and OpenMP
      # (ng-omp), and what the testbed's Makefile reads of the two trees. Nix's hardening flags would slow it: off.
      oracle = pkgs.stdenv.mkDerivation {
        pname = "ngspice-oracle";
        version = "47";
        src = pkgs.fetchgit {
          url = "https://github.com/ngspice/ngspice";
          rev = "refs/tags/ngspice-47";
          hash = "sha256-cb94WEm/r8AWnVMHx9TU9gzV7NaOOLZNMxu6H7hM+nA=";
        };
        nativeBuildInputs = with pkgs; [ autoconf automake libtool bison flex ];
        hardeningDisable = [ "all" ];
        enableParallelBuilding = true;
        dontConfigure = true;
        dontStrip = true;
        # Release 47 does not compile without XSPICE: its warning that `rshunt` needs it names an option that only XSPICE declares.
        # So this oracle passes over, without a word, rshunt, ramptime, noopalter, maxopalter, maxevtiter, autopartial, convlimit,
        # convstep and convabsstep. Ask an ngspice with XSPICE for those (nixpkgs' 45).
        postPatch = ''
          sed -i '/^#else$/{N;/OPT_ENH_RSHUNT/{N;N;N;s/.*/#endif/}}' src/spicelib/analysis/cktsopt.c
          ! grep -A3 '^#else' src/spicelib/analysis/cktsopt.c | grep -q OPT_ENH_RSHUNT
        '';
        buildPhase = ''
          runHook preBuild
          patchShebangs . && ./autogen.sh
          for build in ng:--disable-openmp ng-omp:--enable-openmp; do
            name=''${build%%:*}
            mkdir -p ../$name && pushd ../$name
            $OLDPWD/configure --prefix=$out/$name --disable-debug --without-x --with-readline=no --enable-klu \
              --disable-xspice --disable-cider --disable-osdi ''${build#*:}
            make -j$NIX_BUILD_CORES
            make install
            test -x $out/$name/bin/ngspice
            grep -hE '^CFLAGS = ' Makefile > $out/$name/flags
            grep -q -- ' -O[23]' $out/$name/flags
            popd
          done
          runHook postBuild
        '';
        installPhase = ''
          for part in src/include src/maths/KLU; do
            mkdir -p $out/ngspice-src/$part && cp -r $part/. $out/ngspice-src/$part/
          done
          mkdir -p $out/build/src/include $out/build/src/maths/KLU/.libs
          cp -r ../ng/src/include/. $out/build/src/include/
          cp ../ng/src/maths/KLU/.libs/*.a $out/build/src/maths/KLU/.libs/
        '';
      };

      # Ubuntu's names in scripts that also run on GitHub's machines: what they would install is here already.
      stand-ins = pkgs.symlinkJoin {
        name = "stand-ins";
        paths = [
          (pkgs.writeShellScriptBin "sudo" ''case "$*" in *apt-get*|*"-m pip"*) exit 0 ;; esac; exec "$@"'')
          (pkgs.writeShellScriptBin "apt-get" "exit 0")
        ];
      };
      tools = with pkgs; [
        python zig
        bash coreutils diffutils file findutils gawk gh git gnugrep gnumake gnused gnutar gzip hostname procps unzip util-linux which
        gcc binutils autoconf automake libtool bison flex gnum4 pkg-config
        perf numactl bubblewrap
      ];

      # The caller's git may rewrite https to ssh, which refuses to run where root's files belong to nobody.
      gitconfig = pkgs.writeText "gitconfig" ''
        [safe]
          directory = *
        [credential "https://github.com"]
          helper = !gh auth git-credential
      '';
      spice-env = pkgs.writeShellScriptBin "spice-env" ''
        set -eu
        work=''${SPICE_WORK:-$(dirname "$(cd "$(git rev-parse --path-format=absolute --git-common-dir)/.." && pwd)")/spice-work/claude}
        mkdir -p "$work/work"
        name=$(git config user.name || true) email=$(git config user.email || true)
        exec ${pkgs.bubblewrap}/bin/bwrap --dev-bind / / --tmpfs /home --bind "$HOME" "$HOME" --bind "$work" /home/claude \
          --tmpfs /bin --symlink ${pkgs.bash}/bin/bash /bin/bash --symlink ${pkgs.bash}/bin/sh /bin/sh \
          --setenv PATH "${stand-ins}/bin:${pkgs.lib.makeBinPath tools}:/run/current-system/sw/bin" \
          --setenv GIT_CONFIG_GLOBAL ${gitconfig} --setenv GIT_AUTHOR_NAME "$name" --setenv GIT_AUTHOR_EMAIL "$email" \
          --setenv GIT_COMMITTER_NAME "$name" --setenv GIT_COMMITTER_EMAIL "$email" --chdir "$PWD" -- "$@"
      '';
      spice-setup = pkgs.writeShellScriptBin "spice-setup" ''
        set -eu
        root=$(git rev-parse --show-toplevel)
        exec ${spice-env}/bin/spice-env bash -euc '
          work=/home/claude/work; mkdir -p $work/build $work/testbed-data/model $work/r4/bigdesigns $work/r4/oracle
          cp -n "$0"/tools/desk/* $work/build/
          ln -sfn ${oracle}/* $work/r4/oracle/
          cd "$0/research/testbed"
          [ -e $work/testbed-data/model/libmodel.so ] || { made=$(mktemp -d); bash model/public.sh "$made"; cp -P "$made"/*.so $work/testbed-data/model/; }
          bash remote/setup.sh data' "$root"
      '';
      shell = extra: pkgs.mkShellNoCC {
        packages = tools ++ [ spice-env spice-setup ] ++ extra;
        # A shell for timing: no flag of Nix's own reaches a compiler run by hand.
        hardeningDisable = [ "all" ];
        # One build cache for every worktree of the clone (AGENTS.md), and in this one the compiler of the models.
        shellHook = ''
          top=$(git rev-parse --show-toplevel 2>/dev/null) && [ -e "$top/build/shapes.zig" ] && ln -sfn ${core-models} "$top/core-models"
          common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && export ZIG_LOCAL_CACHE_DIR=''${common%/.git}/.zig-cache
        '';
      };
    in
    {
      packages.${system} = { inherit core-models oracle python zig spice-env spice-setup; default = python; };
      devShells.${system} = {
        default = shell [ ];
        gpu = (shell [ cuda.cuda_nvcc cuda.cuda_cudart cuda.cuda_cuobjdump cuda.cuda_nvdisasm ]).overrideAttrs { LD_LIBRARY_PATH = "/run/opengl-driver/lib"; };
      };
      formatter.${system} = pkgs.nixfmt;
    };
}
