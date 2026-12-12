"""ApproxExp test inputs -> OUTDIR/ae_vec.txt: r in [0, ln2), ccs in [0.70, 1) (FALCON: ccs < 1) plus edge cases
(IEEE-754 bit patterns in hex).

Usage: python3 gen_ae_vectors.py OUTDIR
"""

import math
import os
import random
import sys

from hw_models import d2b


def main():
    out = os.path.join(sys.argv[1], "ae_vec.txt")
    rng = random.Random(5)
    vals = [(0.0, 0.85), (math.log(2) * 0.99999, 0.70), (1e-30, 0.999), (2.0**-40, 0.9999999999)] + [
        (rng.uniform(0, math.log(2)), rng.uniform(0.70, 1.0)) for _ in range(996)
    ]
    with open(out, "w") as f:
        for r, c in vals:
            f.write(f"{d2b(r):016x} {d2b(c):016x}\n")
    print(f"wrote {out}: {len(vals)} ApproxExp inputs")


if __name__ == "__main__":
    main()
