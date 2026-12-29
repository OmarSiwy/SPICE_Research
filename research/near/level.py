"""level.py <folder> <deck.cir> <node> <seed>...   the volts `.op` gives one node, by the program as it is, with the deck's elements in other orders (0: as they stand)."""
import os, random, subprocess, sys
from folded import flat
from contract import write
from start import ENGINE, counted
folder, deck, node = sys.argv[1:4]; os.makedirs(folder, exist_ok=True)
elements, cards = flat(deck); models = [c for c in cards if c.lower().startswith(".model")]
for seed in map(int, sys.argv[4:]):
    mixed = list(elements)
    if seed: random.Random(seed).shuffle(mixed)
    write(os.path.join(folder, "o.cir"), mixed, models + [f".save v({node})", ".op"])
    count, done = counted([ENGINE, "o.cir", "threads=1", "out=o.csv"], os.path.abspath(folder))
    print(f"{os.path.basename(deck)[:-4]} order {seed}: exit {done.returncode}, v({node}) = {open(os.path.join(folder, 'o.csv')).read().split()[-1]}, {count:.0f} M instructions", flush=True)
