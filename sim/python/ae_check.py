"""Compares the ApproxExp outputs of the RTL (OUTDIR/ae_out_<V>.txt) with the Python model:
version A (Horner) must equal FALCON's fpr_expm_p63, version B (Estrin) the model of its arithmetic.
Also reports the accuracy against 2^63 * ccs * exp(-r) computed exactly.

Usage: python3 ae_check.py A|B OUTDIR
"""

import math
import os
import sys
from decimal import Decimal, getcontext
from fractions import Fraction

from hw_models import approxexp_estrin, approxexp_horner, b2d

getcontext().prec = 50


def main():
    ver, outdir = sys.argv[1], sys.argv[2]
    model = approxexp_horner if ver == "A" else approxexp_estrin
    ins = [line.split() for line in open(os.path.join(outdir, "ae_vec.txt"))]
    outs = [int(line, 16) for line in open(os.path.join(outdir, f"ae_out_{ver}.txt"))]
    bad = sum(1 for (x, c), o in zip(ins, outs) if o != model(b2d(int(x, 16)), b2d(int(c, 16))))
    acc = []
    for (x, c), o in zip(ins, outs):
        r, cc = b2d(int(x, 16)), b2d(int(c, 16))
        ex = Fraction(2**63) * Fraction(cc) * Fraction(Decimal(-r).exp())
        acc.append(64 if o == ex else -math.log2(float(abs(Fraction(o) - ex) / ex)))
    ref = "FALCON's fpr_expm_p63" if ver == "A" else "the Estrin model"
    ok = bad == 0 and len(outs) == len(ins)
    name = "approxexp_horner" if ver == "A" else "approxexp_estrin"
    print(
        f"  {name}: {len(outs)}/{len(ins)} outputs, {bad} differ from {ref}; accuracy vs exact: "
        f"min {min(acc):.1f}, mean {sum(acc) / len(acc):.1f} bits -> {'PASS' if ok else 'FAIL'}"
    )
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
