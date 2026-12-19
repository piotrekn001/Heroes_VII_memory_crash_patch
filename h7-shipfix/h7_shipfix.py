"""
Heroes VII v2.2.1 (Uplay, 64-bit) - in-memory fix for the end-turn crash in
native H7AdventureArmy::SetCell (access violation reading 0x618 when an army
leaves a ship while the adventure controller has no selected army).

Nothing on disk is modified; the patch lives only in the running process.
Usage: start the game, then run:  python h7_shipfix.py
"""
import ctypes, ctypes.wintypes as w, struct, subprocess, sys, time

EXE = "MMH7Game-Win64-Shipping.exe"
SITE = 0x14332828D            # mov rax,[r15+534h] / mov rbx,[rax+618h]
RESUME = 0x14332829B          # continue with the hero in rbx
SKIP = 0x1433282D2            # path the game itself takes when there is no hero
ORIG = bytes.fromhex("498b8734050000" "488b9818060000")

k = ctypes.WinDLL("kernel32", use_last_error=True)
k.OpenProcess.restype = w.HANDLE
k.VirtualAllocEx.restype = ctypes.c_void_p
k.VirtualAllocEx.argtypes = [w.HANDLE, ctypes.c_void_p, ctypes.c_size_t, w.DWORD, w.DWORD]
k.ReadProcessMemory.argtypes = [w.HANDLE, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)]
k.WriteProcessMemory.argtypes = [w.HANDLE, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)]
k.VirtualProtectEx.argtypes = [w.HANDLE, ctypes.c_void_p, ctypes.c_size_t, w.DWORD, ctypes.POINTER(w.DWORD)]
k.FlushInstructionCache.argtypes = [w.HANDLE, ctypes.c_void_p, ctypes.c_size_t]

def find_pid():
    out = subprocess.run(["tasklist", "/FI", f"IMAGENAME eq {EXE}", "/FO", "CSV", "/NH"],
                         capture_output=True, text=True).stdout
    for line in out.splitlines():
        parts = line.strip().strip('"').split('","')
        if len(parts) > 1 and parts[0].lower() == EXE.lower():
            return int(parts[1])
    return None

def read(h, addr, n):
    buf = ctypes.create_string_buffer(n); got = ctypes.c_size_t()
    if not k.ReadProcessMemory(h, addr, buf, n, ctypes.byref(got)): return None
    return buf.raw

def write(h, addr, data):
    got = ctypes.c_size_t()
    if not k.WriteProcessMemory(h, addr, data, len(data), ctypes.byref(got)) or got.value != len(data):
        raise SystemExit(f"write failed at {addr:#x} (error {ctypes.get_last_error()})")

def rel32(src_end, dst):
    return struct.pack("<i", dst - src_end)

def main():
    print("Waiting for the game process...")
    # the first process is a short-lived stub that relaunches itself through
    # Ubisoft Connect, so wait until the same pid has been alive for a while
    pid, stable = None, 0
    while stable < 10:
        cur = find_pid()
        stable = stable + 1 if (cur is not None and cur == pid) else 0
        pid = cur
        time.sleep(1)
    h = k.OpenProcess(0x0438, False, pid)   # VM_OPERATION|VM_READ|VM_WRITE|QUERY_INFORMATION
    if not h: raise SystemExit(f"cannot open process {pid} (error {ctypes.get_last_error()})")

    # the executable is decrypted at startup: wait until the expected code is there
    for _ in range(120):
        cur = read(h, SITE, len(ORIG))
        if cur == ORIG: break
        if cur and cur[0] == 0xE9:
            print("Already patched - nothing to do."); return
        time.sleep(1)
    else:
        raise SystemExit("Unexpected code at the patch site - different game version? Nothing changed.")

    cave = None
    for base in range(0x13FFF0000, 0x100000000, -0x10000):   # must be within 2 GB of SITE
        cave = k.VirtualAllocEx(h, base, 0x1000, 0x3000, 0x40)
        if cave: break
    if not cave: raise SystemExit("could not allocate memory near the game image")

    code = bytearray()
    code += bytes.fromhex("498b8734050000")                    # mov rax,[r15+534h]
    code += bytes.fromhex("4885c0")                            # test rax,rax
    code += b"\x0f\x84" + rel32(cave + len(code) + 6, SKIP)    # jz  SKIP   <- the missing null check
    code += bytes.fromhex("488b9818060000")                    # mov rbx,[rax+618h]
    code += bytes.fromhex("4885db")                            # test rbx,rbx
    code += b"\x0f\x84" + rel32(cave + len(code) + 6, SKIP)    # jz  SKIP
    code += b"\xe9" + rel32(cave + len(code) + 5, RESUME)      # jmp RESUME
    write(h, cave, bytes(code))

    patch = b"\xe9" + rel32(SITE + 5, cave) + b"\x90" * (len(ORIG) - 5)
    old = w.DWORD()
    if not k.VirtualProtectEx(h, SITE, len(patch), 0x40, ctypes.byref(old)):
        raise SystemExit(f"VirtualProtectEx failed (error {ctypes.get_last_error()})")
    write(h, SITE, patch)
    k.VirtualProtectEx(h, SITE, len(patch), old.value, ctypes.byref(old))
    k.FlushInstructionCache(h, SITE, len(patch))
    print(f"Patched process {pid}: null check added (code cave at {cave:#x}).")

if __name__ == "__main__":
    main()
