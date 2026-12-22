#!/bin/bash
# Gives a bare Ubuntu 24.04 machine what the testbed needs, at the paths it has at home, so that no script knows where
# it runs. Everything is fetched from its public source at a fixed commit.
#   setup.sh machine    folders, Python packages, and stand-ins for the scripts that share our own machine
#   setup.sh tools      ngspice 45.2 and its KLU from source, and the transistor library (model/public.sh)
#   setup.sh data       the decks, ngspice's answers, the layouts and the matrices, compared with what the repository records
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=/home/claude/work
case $1 in
machine)
  sudo mkdir -p $work && sudo chown -R "$USER" /home/claude
  mkdir -p $work/build $work/testbed-data $work/r4/bigdesigns
  # System-wide: `python3 -I`, which reads the layouts, does not see packages installed for one user.
  sudo python3 -m pip install --quiet --break-system-packages ziglang==0.17.1 numpy==2.5.3 scipy==1.18.1
  printf '#!/bin/bash\nexec "$@"\n' > $work/build/count.sh
  printf '#!/bin/bash\necho "no timing on a runner: its processor is shared and unknown" >&2; exit 5\n' > $work/build/timed.sh
  chmod +x $work/build/*.sh ;;
tools)
  sudo apt-get install -y -q autoconf automake libtool bison flex > /dev/null
  oracle=$work/r4/oracle; source=$(mktemp -d); mkdir -p "$source/build"
  git clone -q https://github.com/ngspice/ngspice "$source/ngspice-src"
  git -C "$source/ngspice-src" checkout -q 724dc77          # the tag ngspice-45.2
  (cd "$source/ngspice-src" && ./autogen.sh) > "$source/log" 2>&1 || { tail -40 "$source/log"; exit 1; }
  (cd "$source/build" && ../ngspice-src/configure --prefix=$oracle/ng --disable-debug --without-x --with-readline=no --enable-klu \
     --disable-xspice --disable-cider --disable-osdi --disable-openmp && make -j4 && make install) > "$source/log" 2>&1 || { tail -40 "$source/log"; exit 1; }
  # What the Makefile reads of the two trees.
  for part in ngspice-src/src/include ngspice-src/src/maths/KLU build/src/include build/src/maths/KLU/.libs; do
    mkdir -p "$oracle/$part"; cp -r "$source/$part/." "$oracle/$part/"
  done
  bash "$here/model/public.sh" "$source/model"
  mkdir -p $work/testbed-data/model; cp -P "$source"/model/*.so $work/testbed-data/model/ ;;
data)
  cd "$here"
  make -s
  python3 cases.py
  python3 -I sky130.py $work/r4/bigdesigns
  python3 -I layouts.py
  python3 remote/check.py ;;
esac
