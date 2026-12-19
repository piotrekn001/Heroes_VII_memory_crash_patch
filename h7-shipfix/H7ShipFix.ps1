# Might & Magic Heroes VII - "ship crash" fix (end-of-turn crash when an AI army leaves a ship)
#
# Adds a missing null check to the native function H7AdventureArmy::SetCell in the
# RUNNING game. No game file is modified; the fix is gone when the game closes.
# Run this (via H7ShipFix.bat) every time you start the game.

$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class H7ShipFix
{
    [DllImport("kernel32", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32", SetLastError = true)] static extern bool ReadProcessMemory(IntPtr h, IntPtr addr, byte[] buf, IntPtr size, out IntPtr read);
    [DllImport("kernel32", SetLastError = true)] static extern bool WriteProcessMemory(IntPtr h, IntPtr addr, byte[] buf, IntPtr size, out IntPtr written);
    [DllImport("kernel32", SetLastError = true)] static extern IntPtr VirtualAllocEx(IntPtr h, IntPtr addr, IntPtr size, uint type, uint protect);
    [DllImport("kernel32", SetLastError = true)] static extern bool VirtualProtectEx(IntPtr h, IntPtr addr, IntPtr size, uint protect, out uint old);
    [DllImport("kernel32", SetLastError = true)] static extern bool FlushInstructionCache(IntPtr h, IntPtr addr, IntPtr size);
    [DllImport("kernel32", SetLastError = true)] static extern bool CloseHandle(IntPtr h);

    // mov rax,[r15+534h] ; mov rbx,[rax+618h]      <- crashes when rax is null
    static readonly byte[] Head = { 0x49, 0x8B, 0x87, 0x34, 0x05, 0x00, 0x00, 0x48, 0x8B, 0x98, 0x18, 0x06, 0x00, 0x00 };
    // mov r8b,12h ; mov dl,2 ; mov rcx,rbx ; call ...
    static readonly byte[] Tail = { 0x41, 0xB0, 0x12, 0xB2, 0x02, 0x48, 0x89, 0xD9, 0xE8 };

    static bool Match(byte[] d, int at, byte[] pat)
    {
        for (int i = 0; i < pat.Length; i++) if (d[at + i] != pat[i]) return false;
        return true;
    }

    static byte[] Read(IntPtr h, long addr, int n)
    {
        byte[] b = new byte[n]; IntPtr got;
        if (!ReadProcessMemory(h, (IntPtr)addr, b, (IntPtr)n, out got) || (long)got != n) return null;
        return b;
    }

    static void Write(IntPtr h, long addr, byte[] data)
    {
        IntPtr got;
        if (!WriteProcessMemory(h, (IntPtr)addr, data, (IntPtr)data.Length, out got) || (long)got != data.Length)
            throw new Exception("Writing to the game process failed (error " + Marshal.GetLastWin32Error() + ").");
    }

    static void Rel32(byte[] code, int at, long from, long to)
    {
        long rel = to - from;
        if (rel > int.MaxValue || rel < int.MinValue) throw new Exception("Jump target out of range.");
        BitConverter.GetBytes((int)rel).CopyTo(code, at);
    }

    // Returns: 1 = patched now, 2 = was already patched, 0 = code not found (yet)
    public static int Apply(int pid, out string info)
    {
        info = "";
        Process p = Process.GetProcessById(pid);
        long imageBase = (long)p.MainModule.BaseAddress;
        int imageSize = p.MainModule.ModuleMemorySize;

        IntPtr h = OpenProcess(0x0438, false, pid); // VM_OPERATION | VM_READ | VM_WRITE | QUERY_INFORMATION
        if (h == IntPtr.Zero) throw new Exception("Cannot open the game process (error " + Marshal.GetLastWin32Error() + "). Try 'Run as administrator'.");
        try
        {
            long site = -1; int hits = 0; bool patched = false;
            const int chunk = 1 << 20, overlap = 64;
            for (long off = 0; off < imageSize; off += chunk)
            {
                int n = (int)Math.Min(chunk + overlap, imageSize - off);
                byte[] d = Read(h, imageBase + off, n);
                if (d == null) continue;
                int last = Math.Min(n - (Head.Length + Tail.Length), chunk - 1);
                for (int i = 0; i <= last; i++)
                {
                    if (!Match(d, i + Head.Length, Tail)) continue;
                    if (Match(d, i, Head)) { site = imageBase + off + i; hits++; patched = false; }
                    else if (d[i] == 0xE9 && d[i + 5] == 0x90 && d[i + 13] == 0x90) { site = imageBase + off + i; hits++; patched = true; }
                }
            }
            if (hits == 0) return 0;
            if (hits > 1) throw new Exception("The code signature matched " + hits + " places - unsupported game version. Nothing was changed.");
            if (patched) { info = "0x" + site.ToString("X"); return 2; }

            // After the signature: mov r8b,12h(3) mov dl,2(2) mov rcx,rbx(3) call(5) test rbx,rbx(3) je short(2)
            byte[] after = Read(h, site + Head.Length, 18);
            if (after == null || after[13] != 0x48 || after[14] != 0x85 || after[15] != 0xDB || after[16] != 0x74)
                throw new Exception("Unexpected code after the signature - unsupported game version. Nothing was changed.");
            long resume = site + Head.Length;
            long skip = site + Head.Length + 18 + (sbyte)after[17];   // where the game itself goes when there is no hero

            long cave = 0;
            for (long a = (imageBase & ~0xFFFFL) - 0x10000; a > imageBase - 0x70000000L && a > 0x10000; a -= 0x10000)
            {
                cave = (long)VirtualAllocEx(h, (IntPtr)a, (IntPtr)0x1000, 0x3000, 0x40);
                if (cave != 0) break;
            }
            if (cave == 0) throw new Exception("Could not allocate memory near the game image.");

            byte[] c = new byte[40];
            Array.Copy(Head, 0, c, 0, 7);                    // mov rax,[r15+534h]
            c[7] = 0x48; c[8] = 0x85; c[9] = 0xC0;           // test rax,rax
            c[10] = 0x0F; c[11] = 0x84;                      // jz skip          <- the missing null check
            Rel32(c, 12, cave + 16, skip);
            Array.Copy(Head, 7, c, 16, 7);                   // mov rbx,[rax+618h]
            c[23] = 0x48; c[24] = 0x85; c[25] = 0xDB;        // test rbx,rbx
            c[26] = 0x0F; c[27] = 0x84;                      // jz skip
            Rel32(c, 28, cave + 32, skip);
            c[32] = 0xE9;                                    // jmp resume
            Rel32(c, 33, cave + 37, resume);
            Write(h, cave, c);

            byte[] j = new byte[Head.Length];
            for (int i = 0; i < j.Length; i++) j[i] = 0x90;
            j[0] = 0xE9; Rel32(j, 1, site + 5, cave);        // jmp cave ; nop...
            uint old;
            if (!VirtualProtectEx(h, (IntPtr)site, (IntPtr)j.Length, 0x40, out old))
                throw new Exception("VirtualProtectEx failed (error " + Marshal.GetLastWin32Error() + ").");
            Write(h, site, j);
            VirtualProtectEx(h, (IntPtr)site, (IntPtr)j.Length, old, out old);
            FlushInstructionCache(h, (IntPtr)site, (IntPtr)j.Length);
            info = "0x" + site.ToString("X");
            return 1;
        }
        finally { CloseHandle(h); }
    }
}
'@

$exeName = 'MMH7Game-Win64-Shipping'

if (-not [Environment]::Is64BitProcess) {
    Write-Host 'This script must run in 64-bit PowerShell.' -ForegroundColor Red
    exit 1
}

Write-Host 'Heroes VII ship crash fix'
Write-Host 'Waiting for the game (start it now if it is not running)...'

function Wait-ForGame {
    # The first process can be a short-lived stub that relaunches itself through
    # Ubisoft Connect / Steam, so wait until the same process has been alive for a while.
    $id = $null; $stable = 0
    while ($stable -lt 8) {
        $p = Get-Process -Name $exeName -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -Last 1
        if ($p -and $p.Id -eq $id) { $stable++ } else { $stable = 0 }
        $id = if ($p) { $p.Id } else { $null }
        Start-Sleep -Seconds 1
    }
    return $id
}

while ($true) {
    $id = Wait-ForGame
    try {
        # The executable may still be unpacking itself; retry for up to two minutes.
        $result = 0; $info = ''
        for ($try = 0; $try -lt 24 -and $result -eq 0; $try++) {
            $result = [H7ShipFix]::Apply($id, [ref]$info)
            if ($result -eq 0) { Start-Sleep -Seconds 5 }
        }
    } catch {
        if (-not (Get-Process -Id $id -ErrorAction SilentlyContinue)) {
            Write-Host 'The game process exited before the fix could be applied. Waiting for the game again...' -ForegroundColor Yellow
            continue
        }
        Write-Host "Failed: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
    switch ($result) {
        1 { Write-Host "Fix applied (process $id, code at $info). You can play now." -ForegroundColor Green; exit 0 }
        2 { Write-Host "The fix is already applied to this game process ($info)." -ForegroundColor Green; exit 0 }
        default {
            Write-Host 'Could not find the code to patch. This game version is not supported (only the 64-bit v2.2.1 executable is). Nothing was changed.' -ForegroundColor Yellow
            exit 2
        }
    }
}
