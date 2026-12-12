"""
Bit-exact Python models of the hardware's ApproxExp and BerExp (with the simulation stand-ins for the
Xilinx floating-point cores), and FALCON's BerExp decision rule.

Doubles are Python floats: multiply and subtract round to nearest even, like the cores.
"""

import math
import struct

from falcon_expm_model import C as FC
from falcon_expm_model import berexp_z as falcon_berexp_z
from falcon_expm_model import fpr_expm_p63

M64 = (1 << 64) - 1


def b2d(b):
    return struct.unpack(">d", struct.pack(">Q", b))[0]


def d2b(f):
    return struct.unpack(">Q", struct.pack(">d", f))[0]


INV_LN_2 = b2d(0x3FF71547652B82FE)  # 1/ln(2)
LN_2 = b2d(0x3FE62E42FEFA3BDC)  # 0.69314718056 (the specification's constant)
POW_2_63_SUB_1 = b2d(0x43DFFFFFFFFFFFFF)  # 2^63 - 1024


def approxexp_horner(r, ccs):
    """Version A: Horner's Method, identical to FALCON's fpr_expm_p63."""
    return fpr_expm_p63(r, ccs)


def approxexp_estrin(r, ccs):
    """Version B: Estrin's Scheme as approxexp_estrin.sv computes it: products (a*b) >> 63,
    final ((R + 1) * Z) >> 63."""

    def m(a, b):
        return (a * b) >> 63

    z = math.floor(r * 2.0**63)
    c63 = math.floor(ccs * 2.0**63)

    def ck(k):  # magnitude of the coefficient of z^k
        return FC[12 - k]

    t = [ck(2 * j) - m(z, ck(2 * j + 1)) for j in range(6)] + [ck(12)]
    p2 = m(z, z)
    p4 = m(p2, p2)
    p8 = m(p4, p4)
    p = [t[0] + m(p2, t[1]), t[2] + m(p2, t[3]), t[4] + m(p2, t[5]), t[6]]
    q = [p[0] + m(p4, p[1]), p[2] + m(p4, p[3])]
    rr = q[0] + m(p8, q[1])
    return m(rr + 1, c63)


def z_berexp_int(x, ccs, approxexp):
    """Versions A and B: z = (2 ApproxExp(r, ccs) - 1) >> min(s, 63)."""
    s = math.floor(x * INV_LN_2)  # double_mult, then floor
    r = x - float(s) * LN_2  # int_to_double, double_mult, double_sub
    y = approxexp(r, ccs)
    return (((y << 1) - 1) & M64) >> min(s, 63)


def z_berexp_fpexp(x, ccs):
    """Version C: z = 2 round(exp(-x) * (ccs * (2^63 - 1024))); exp() as the stand-in computes it
    (C library). The Xilinx core can differ in the last bit of exp(-x)."""
    e = math.exp(-x)
    cs = ccs * POW_2_63_SUB_1
    q = round(e * cs)  # round to nearest, ties to even
    return (q << 1) & M64


def z_hw(version, x, ccs):
    if version == "A":
        return z_berexp_int(x, ccs, approxexp_horner)
    if version == "B":
        return z_berexp_int(x, ccs, approxexp_estrin)
    return z_berexp_fpexp(x, ccs)


def decide(z, ps):
    """BerExp's decision with random bytes ps (first byte compared with z[63:56])."""
    for i, p in zip(range(56, -8, -8), ps):
        w = p - ((z >> i) & 0xFF)
        if w:
            return int(w < 0)
    return 0


def falcon_z(x, ccs):
    """z of FALCON's reference BerExp."""
    return falcon_berexp_z(x, ccs)[0]
