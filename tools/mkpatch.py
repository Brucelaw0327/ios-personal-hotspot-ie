#!/usr/bin/env python3
"""跳过 rlmGenerateMiOuiIE 的 4 字节 patch：cbz w8, 0x1a7f24 -> b 0x1a7f24

用法: python3 mkpatch.py <stock.ko> <out.ko>
仅适用于 wlan_drv_gen4m_6985_6639.ko（MT6985 / MT6639）
已验证 OS3.0.305.0 与 OS4.0.3.0 的驱动上下文/函数一致
"""
import sys
import hashlib

CTX_OFF = 0xE2000 + 0x1A7ECC      # readelf -SW 的 .text sh_offset + 段内偏移
PATCH_OFF = 0xE2000 + 0x1A7ED8
# mov w8,#0xa3fc / movk w8,#0x17,lsl#16 / ldrb w8,[x0,x8] / cbz w8,0x1a7f24
ORIG_CTX = bytes.fromhex("887f9452e802a0720868683868020034")
PATCHED_CTX = bytes.fromhex("887f9452e802a0720868683813000014")
PATCH = bytes.fromhex("13000014")


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    src, dst = sys.argv[1], sys.argv[2]
    data = bytearray(open(src, "rb").read())

    ctx = bytes(data[CTX_OFF:CTX_OFF + 16])
    if ctx != ORIG_CTX:
        sys.exit("上下文不匹配: %s（期望 %s）\n驱动版本可能不同，不要套用本偏移"
                 % (ctx.hex(), ORIG_CTX.hex()))

    data[PATCH_OFF:PATCH_OFF + 4] = PATCH

    out_ctx = bytes(data[CTX_OFF:CTX_OFF + 16])
    if out_ctx != PATCHED_CTX:
        sys.exit("写入后复核失败: %s" % out_ctx.hex())

    open(dst, "wb").write(data)
    print("ok      %s  %d bytes" % (dst, len(data)))
    print("ctx     %s -> %s" % (ctx.hex(), out_ctx.hex()))
    print("sha256  stock = %s" % hashlib.sha256(open(src, "rb").read()).hexdigest())
    print("sha256  out   = %s" % hashlib.sha256(bytes(data)).hexdigest())


if __name__ == "__main__":
    main()
