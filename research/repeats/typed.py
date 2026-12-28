"""typed.py <deck.cir> [unlike]   the deck as a user types it, on standard output: the analysis of its `.control` block as a card, the first nodes saved.
`unlike`: every transistor's width off by up to 2%, each by its own draw."""
import random, re, sys
body, _, block = open(sys.argv[1]).read().partition("\n.control")
body = "\n".join(l for l in body.split("\n") if not l.startswith(".options acct") and l.strip() != ".end")
if "unlike" in sys.argv:
    draw = random.Random(7)
    body = re.sub(r"(?m)^(m\S* .*?\bw=)(\S+)", lambda m: f"{m[1]}{float(m[2]) * (1 + draw.uniform(-.02, .02)):.8g}", body)
print(body)
if block:
    asked = re.search(r"(?m)^ *((?:op|dc|ac|tran|noise)\b.*)$", block)[1].strip()
    kept = re.search(r"wrdata \S+ (.*)", block)
    if kept: print(".save " + " ".join(kept[1].split()[:4]))
    print("." + asked)
print(".end")
