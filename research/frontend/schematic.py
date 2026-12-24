"""A flat xschem schematic in, its SPICE lines out: enough for a process kit's test drawings, one device each, and read
as data (xschem itself runs the Tcl a drawing may hold).

A component stands at a place, flipped and then turned by quarters; its symbol's pins, in their order in the symbol
file, are joined by wires and named by labels; its line is the symbol's `format` with its attributes filled in, those
of the symbol's `template` where it gives none.
Cites: xschem 3.4 `xschem.h` (`ROTATION`: the flip first), its developer's guide (`.sch` and `.sym` files).
"""
import re

# xschem's own symbols, which no kit holds: the pins and the line.
OWN = {
    "vsource": ([(0, -30), (0, 30)], "@name @pinlist @value"),
    "res": ([(0, -30), (0, 30)], "@name @pinlist @value m=@m"),
    "ammeter": ([(0, -30), (0, 30)], "@name @pinlist 0"),
}
LABELS = ("lab_pin", "gnd", "vdd")


def records(text):
    """The records of a drawing: a letter, the bare words after it, and its blocks in braces with the escapes undone."""
    at, found = 0, []
    while (start := re.compile(r"\S").search(text, at)) is not None:
        at, letter, words, blocks = start.end(), text[start.start()], [], []
        while at < len(text) and text[at] != "\n":
            if text[at] != "{":
                word = re.compile(r"[^\s{]+|\s").match(text, at)
                words += word[0].split()
                at = word.end()
                continue
            depth, begin = 1, at + 1
            while depth:
                at += 1
                if text[at] == "\\":
                    at += 1
                else:
                    depth += {"{": 1, "}": -1}.get(text[at], 0)
            blocks.append(re.sub(r"\\(.)", r"\1", text[begin:at], flags=re.S))
            at += 1
        found.append((letter, words, blocks))
    return found


def attributes(block):
    """`key=value` pairs; a value in double quotes keeps what a backslash guards in it."""
    pairs = re.findall(r'(\w+)=("(?:\\.|[^"\\])*"|\S*)', block, re.S)
    return {key: re.sub(r"\\(.)", r"\1", value[1:-1], flags=re.S) if value[:1] == '"' else value for key, value in pairs}


def symbol(path):
    """The pins of a symbol in their order, its `format`, and what it gives where a component is silent."""
    pins, form, given = [], "", {}
    for letter, words, blocks in records(path.read_text()):
        if letter == "B" and words[0] == "5":
            x1, y1, x2, y2 = map(float, words[1:5])
            pins.append(((x1 + x2) / 2, (y1 + y2) / 2))
        elif letter in "KG" and blocks and "format=" in blocks[0]:
            told = attributes(blocks[0])
            form, given = told["format"], attributes(told.get("template", ""))
    return pins, form, given


def placed(pin, x, y, turns, flipped):
    px, py = (-pin[0] if flipped else pin[0]), pin[1]
    for _ in range(turns):
        px, py = -py, px
    return round(x + px, 1), round(y + py, 1)


def on(point, wire):
    (x, y), (x1, y1, x2, y2) = point, wire
    return min(x1, x2) <= x <= max(x1, x2) and min(y1, y2) <= y <= max(y1, y2) and (x2 - x1) * (y - y1) == (y2 - y1) * (x - x1)


def netlist(path, kit):
    """The element lines of the drawing at `path`, and the text of its code blocks. `kit` holds the kit's symbols."""
    wires, labels, parts, code = [], [], [], []
    for letter, words, blocks in records(path.read_text()):
        if letter == "N":
            wires.append(tuple(map(float, words[:4])))
        elif letter == "C":
            name = blocks[0].rsplit("/", 1)[-1].removesuffix(".sym")
            told = attributes(blocks[1])
            x, y, turns, flipped = float(words[0]), float(words[1]), int(words[2]), int(words[3])
            if name in LABELS:
                labels.append(((x, y), told.get("lab", "0" if name == "gnd" else name)))
            elif name == "code_shown":
                code.append(told["value"])
            elif name in OWN or blocks[0].startswith("symbols/"):
                pins, form, given = (*OWN[name], {"m": "1"}) if name in OWN else symbol(kit / blocks[0])
                parts.append(([placed(pin, x, y, turns, flipped) for pin in pins], form, given | told))
    # Wires that touch are one net.
    nets = list(range(len(wires)))
    for a, one in enumerate(wires):
        for b, two in enumerate(wires[:a]):
            if any(on(end, other) for end, other in ((one[:2], two), (one[2:], two), (two[:2], one), (two[2:], one))):
                nets = [nets[b] if net == nets[a] else net for net in nets]
    named = {}
    for place, label in labels:
        for wire, net in zip(wires, nets):
            if on(place, wire):
                named[net] = label

    def node(pin):
        label = next((label for place, label in labels if place == pin), None)
        net = next((net for wire, net in zip(wires, nets) if on(pin, wire)), None)
        if label is None and net is None:
            raise ValueError(f"{path.name}: a pin at {pin} hangs in the air")
        found = label or named.get(net, f"net{net}")
        return "0" if found.upper() == "GND" else found

    lines = []
    for pins, form, told in parts:
        line = form.replace("@pinlist", " ".join(map(node, pins)))
        lines.append(re.sub(r"@(\w+)", lambda m: told[m[1]], line))
    return lines, code
