"""Builds joker.dll: reads the conversion function's code from the game's exe (signature.h), compiles joker.c and tests
the result without the game. Needs: pip install capstone pefile numpy ziglang (in a folder given with --deps).

    python -I build.py GAME_EXE --deps DIR [--deps DIR ...] [--rva 0x4b86ccc] [--table 0x7eb0018]

--table: where the AI character's function table is (only for the test). --rva: where the function is in this version of the exe (found by reading the code; the Dec 2026 update 3.12).
"""
import argparse, ctypes, os, struct, subprocess, sys
ap = argparse.ArgumentParser()
ap.add_argument("exe"); ap.add_argument("--deps", action="append", default=[]); ap.add_argument("--rva", default="0x4b86ccc"); ap.add_argument("--table", default="0x7eb0018")
ap.add_argument("--list", default="0x503d288"); o = ap.parse_args()
sys.path[:0] = o.deps
import capstone, pefile
HERE = os.path.dirname(os.path.abspath(__file__))
LEN, IFACE = 0xE8, 0x750          # up to and including the call that tells the other players
pe = pefile.PE(o.exe, fast_load=True)
text = next(s for s in pe.sections if s.Name.rstrip(b"\0") == b".text")
with open(o.exe, "rb") as f:
    f.seek(text.PointerToRawData); code = f.read(min(text.SizeOfRawData, text.Misc_VirtualSize))
at = int(o.rva, 16) - text.VirtualAddress
sig, mask = bytearray(code[at:at + LEN]), bytearray(b"\1" * LEN)
md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64); md.detail = True
end = 0
for i in md.disasm(bytes(sig), 0):
    if i.mnemonic == "call" and i.bytes[0] == 0xE8: mask[i.address + 1:i.address + 5] = bytes(4)
    elif "rip" in i.op_str: mask[i.address + i.disp_offset:i.address + i.disp_offset + 4] = bytes(4)
    end = i.address + i.size
sig, mask = sig[:end], mask[:end]
assert len(sig) == len(mask) > 200 and struct.pack("<i", -IFACE) in sig, "not the function expected"
row = lambda b: ",".join(map(str, b))
with open(os.path.join(HERE, "signature.h"), "w", newline="\n") as f:
    f.write("/* made by build.py from the game's exe: the conversion function's code; 0 in the mask = an address, not compared */\n"
            f"#define SIG_LEN {end}\n#define AI_IFACE {IFACE:#x}\nstatic const unsigned char SIG[] = {{{row(sig)}}};\n"
            f"static const unsigned char SIG_MASK[] = {{{row(mask)}}};\n")
dll = os.path.join(HERE, "joker.dll")
env = dict(os.environ, PYTHONPATH=os.pathsep.join(o.deps))
subprocess.run([sys.executable, "-m", "ziglang", "cc", "-target", "x86_64-windows-gnu", "-O2", "-Wall", "-Wextra", "-shared",
                "-fno-stack-protector", "-fno-sanitize=all", "-s", os.path.join(HERE, "joker.c"),
                "-lkernel32", "-o", dll], check=True, env=env)

# ---- tests, no game: the scan on the exe's code, then calls with a made-up Lua stack
d = ctypes.CDLL(dll); d.joker_scan.restype = ctypes.c_int64; d.joker_scan.argtypes = [ctypes.c_char_p, ctypes.c_uint64]
assert d.joker_scan(code, len(code)) == at, "the function isn't found, or not only there"
broken = bytearray(code[at:at + end]); broken[5] ^= 1
assert d.joker_scan(bytes(broken), end) == -2
assert d.joker_scan(code[at:at + end] * 2, 2 * end) == -3
def call(fn, *vals):
    st = (ctypes.c_uint64 * 64)(); base = ctypes.addressof(st)
    for k, v in enumerate(vals, 1):
        st[2 * k] = struct.unpack("<Q", struct.pack("<d" if isinstance(v, float) else "<q", v))[0]; st[2 * k + 1] = 0x13 if isinstance(v, float) else 3
    ci = (ctypes.c_uint64 * 2)(base, 0); L = (ctypes.c_uint64 * 16)(); L[2] = base + 16 * (len(vals) + 1); L[4] = ctypes.addressof(ci)
    n = fn(ctypes.byref(L)); top = (L[2] - base) // 8
    return None if n == 0 else struct.unpack("<q", struct.pack("<Q", st[top - 2]))[0]
assert call(d.joker_check, 1, 1.5) is None and call(d.joker_check) is None
assert call(d.joker_check, 0x4A4F4B45, 1.5) == -2      # python.exe isn't the game: not found
assert call(d.joker_convert, 1, 2, 0.8) == -1 and call(d.joker_convert, 1, 2, 0.8, 99) == -1
assert call(d.joker_convert, 1, 2, 0.8, 1.0) == -2
# ---- ending a surrender: the functions found in the exe, laid out as the game loads it
u64 = lambda b, o: struct.unpack_from("<Q", b, o)[0]
with open(o.exe, "rb") as f: raw = f.read()
img = ctypes.create_string_buffer(max(s.VirtualAddress + s.Misc_VirtualSize for s in pe.sections)); base = ctypes.addressof(img)
for s in pe.sections: ctypes.memmove(base + s.VirtualAddress, raw[s.PointerToRawData:s.PointerToRawData + min(s.SizeOfRawData, s.Misc_VirtualSize)], min(s.SizeOfRawData, s.Misc_VirtualSize))
tab = (ctypes.c_uint64 * 0x260)(*[u64(img, int(o.table, 16) + 8 * i) - pe.OPTIONAL_HEADER.ImageBase + base for i in range(0x260)])
u = (ctypes.c_uint64 * 7)(); d.joker_undo.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
assert d.joker_undo(tab, u) == 1, "ending a surrender: the code isn't the one expected"
found = [hex(x - base) for x in u[:6]] + [hex(u[6] & 0xFFFFFFFF)]
print("ending a surrender:", *found)
assert found == ["0x4ea149c", "0x4c50588", "0x4c6d928", "0x4c6cae8", "0x4c6e008", "0x4c6da34", "0x4bc"] or o.rva != "0x4b86ccc"
wrong = (ctypes.c_uint64 * 0x260)(*tab); wrong[0xD08 // 8] += 1
assert d.joker_undo(wrong, u) == 0
# the player state's function for the list of surrendered enemies (--list: where it is in the exe)
lst = (ctypes.c_uint64 * 0x200)(); lst[0xA58 // 8] = base + int(o.list, 16); d.joker_off_list.restype = ctypes.c_void_p; d.joker_off_list.argtypes = [ctypes.c_void_p]
off = d.joker_off_list(lst); assert off and (off - base == 0x5050808 or o.rva != "0x4b86ccc"), "off the list: the code isn't the one expected"
lst[0xA58 // 8] += 1; assert not d.joker_off_list(lst)
assert call(d.joker_calm, 5) == -2 and call(d.joker_calm, 5, 6) == -1
# ... and what is done with them, on a made-up AI
P, I, B, log = ctypes.c_void_p, ctypes.c_int32, ctypes.c_uint8, []
ai = ctypes.create_string_buffer(0x2290); A = ctypes.addressof(ai); tags = ctypes.create_string_buffer(0x500)
def forbid(a, i, on): log.append(("forbid", i, on)); ai[0xE48 + i] = ai[0xE48 + i][0] + (1 if on else -1)
def respawn(a, c, i): log.append(("gun", c - A, i)); struct.pack_into("<Q", ai, 0xDC0, 1234)
def target(a, i): log.append(("equip", i, struct.unpack_from("<i", ai, 0xE40)[0]))
cb = [ctypes.CFUNCTYPE(P)(lambda: ctypes.addressof(tags)), ctypes.CFUNCTYPE(None, P, P, I)(lambda a, t, n: log.append(("tag", t - ctypes.addressof(tags), n))),
      ctypes.CFUNCTYPE(None, P, B)(lambda a, x: log.append(("stance", x))), ctypes.CFUNCTYPE(None, P, I, B)(forbid), ctypes.CFUNCTYPE(None, P, P, I)(respawn), ctypes.CFUNCTYPE(None, P, I)(target)]
fake = (ctypes.c_uint64 * 7)(*[ctypes.cast(c, P).value for c in cb], 0x4BC); d.joker_end.argtypes = [P, P]; d.joker_end.restype = None
def surrendered(gun):
    log.clear(); ctypes.memset(ai, 0, 0x2290); ai[0x1E35] = 1
    for i in (0, 1, 2, 3, 4, 6): ai[0xE48 + i] = 1
    for off, v in ((0xCA0, 3), (0xE44, 1), (0xE40, 1), (0xCB8, -1)): struct.pack_into("<i", ai, off, v)
    for off, v in ((0x1FE0, 77), (0x20A8, 77), (0xDC0, gun)): struct.pack_into("<Q", ai, off, v)
    d.joker_end(A, fake)
surrendered(0)
assert log == [("forbid", i, 0) for i in (0, 1, 2, 3, 4, 6)] + [("tag", 0x4BC, -1), ("tag", 0x4B0, -1), ("stance", 4), ("gun", 0xC98, 1), ("equip", 1, -1)], log
assert ai[0x1E35] == b"\0" and not any(ai[0xE48:0xE4F]) and u64(ai, 0x20A8) == 0 and u64(ai, 0x1FE0) == 77
surrendered(99); assert ("gun", 0xC98, 1) not in log and log[-1] == ("equip", 1, 1)
print(f"joker.dll built: {os.path.getsize(dll)} bytes, signature {end} bytes ({end - sum(mask)} skipped), found once at {o.rva}; tests passed")
