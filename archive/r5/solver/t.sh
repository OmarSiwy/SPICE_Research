OMIN=-1 OMAX=-1 ./thin data/$1.bin $2; OMIN=1 ./thin data/$1.bin $2 | tail -n +2
