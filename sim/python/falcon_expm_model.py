"""
Bit-exact Python model of the exp(-x) computation in FALCON's SamplerZ.

Source: the FALCON reference implementation (PQClean crypto_sign/falcon-512/clean):
    fpr.c   fpr_expm_p63(x, ccs)  ~ 2^63 * ccs * exp(-x)  for 0 <= x < ln2
    sign.c  BerExp(p, x, ccs)     z ~ 2^64 * ccs * exp(-x), then compared with random bytes

FALCON's fpr type is an IEEE-754 binary64 double (emulated with integers in the
"clean" build, but with the same round-to-nearest-even results), so fpr_mul and
fpr_sub are modeled with Python float arithmetic. fpr_trunc truncates toward zero.

The 64x64 -> top-64-bit product in fpr_expm_p63 is computed in C from 32-bit
halves; that computation is exact, so it equals (z * y) >> 64 here.
"""

import struct

M64 = (1 << 64) - 1


def bits_to_double(b):
    return struct.unpack(">d", struct.pack(">Q", b))[0]


def double_to_bits(f):
    return struct.unpack(">Q", struct.pack(">d", f))[0]


# Constants from fpr.h (as raw binary64 bit patterns)
FPR_LOG2 = bits_to_double(4604418534313441775)  # ln(2)
FPR_INV_LOG2 = bits_to_double(4609176140021203710)  # 1/ln(2)
FPR_PTWO63 = bits_to_double(4890909195324358656)  # 2^63

# fpr_expm_p63 coefficients from fpr.c (FACCT polynomial, scaled by 2^63)
C = [
    0x00000004741183A3,
    0x00000036548CFC06,
    0x0000024FDCBF140A,
    0x0000171D939DE045,
    0x0000D00CF58F6F84,
    0x000680681CF796E3,
    0x002D82D8305B0FEA,
    0x011111110E066FD0,
    0x0555555555070F00,
    0x155555555581FF00,
    0x400000000002B400,
    0x7FFFFFFFFFFF4800,
    0x8000000000000000,
]


def fpr_trunc(x):
    """Truncate toward zero to a signed 64-bit integer (|x| < 2^63 assumed, as in FALCON)."""
    return int(x)


def mulhi64(z, y):
    """Top 64 bits of the 128-bit product, as the 32-bit-halves code in fpr.c computes."""
    return (z * y) >> 64


def fpr_expm_p63(x, ccs, return_poly=False):
    """
    ~ 2^63 * ccs * exp(-x) for 0 <= x < ln2, as an integer.
    With return_poly=True also returns the Horner result before the ccs scaling,
    ~ 2^63 * exp(-x), which is FALCON's exp(-x) approximation by itself.
    """
    y = C[0]
    z = (fpr_trunc(x * FPR_PTWO63) << 1) & M64  # x as a 64-bit fraction
    for u in range(1, len(C)):
        y = (C[u] - mulhi64(z, y)) & M64  # Horner: y = C[u] - z*y
    poly = y
    z = (fpr_trunc(ccs * FPR_PTWO63) << 1) & M64  # ccs as a 64-bit fraction
    y = mulhi64(z, y)
    return (y, poly) if return_poly else y


def berexp_z(x, ccs):
    """
    The 64-bit value BerExp compares against random bytes: z ~ 2^64 * ccs * exp(-x).
    Returns (z, s, r): s = number of ln2 steps (saturated at 63), r = reduced argument.
    """
    s = fpr_trunc(x * FPR_INV_LOG2)  # fpr_trunc(fpr_mul(x, fpr_inv_log2))
    r = x - float(s) * FPR_LOG2  # fpr_sub(x, fpr_mul(fpr_of(s), fpr_log2))
    s = min(s, 63)  # the sw ^= ... saturation in sign.c
    z = (((fpr_expm_p63(r, ccs) << 1) - 1) & M64) >> s
    return z, s, r
