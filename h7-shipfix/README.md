# Heroes VII – ship crash fix

Unofficial fix for a crash in **Might & Magic Heroes VII** (v2.2.1, 64-bit): the game crashes
during the AI's turn (after you press the end-turn hourglass), at the moment an AI hero steps
off a ship onto land.

## How to use

1. Put `H7ShipFix.bat` and `H7ShipFix.ps1` in the same folder (anywhere).
2. Double-click `H7ShipFix.bat` and accept the Windows administrator (UAC) prompt. The tool
   needs it when the game itself runs as administrator; otherwise it fails with "Access denied".
3. Start the game as usual (the order of steps 2 and 3 does not matter).
4. Wait for the green "Fix applied" message, then load your save and play.

Repeat this each time you start the game – the fix is applied to the running game only and
disappears when the game closes. **No game files are modified**, so there is nothing to
uninstall and nothing for the launcher to "repair".

Requirements: Windows with PowerShell 5.1 (included in Windows 10/11). Nothing to install.

## Is it this crash?

Open `Documents\My Games\Might & Magic Heroes VII\MMH7Game\Logs\Launch.log` after a crash.
On the Ubisoft Connect version the first line after `Fatal error!` is:

    Address = 0x43328294 (filename not found) [in ...\MMH7Game-Win64-Shipping.exe]

On other editions the address can differ. The tool does not rely on the address: it looks for
the faulty code by its byte signature and refuses to change anything if it does not find
exactly one match.

## What is wrong in the game

The native function `H7AdventureArmy::SetCell` handles an army moving to a new map cell.
In the "army leaves its ship" branch it reads the adventure controller's `mSelectedArmy`
and then that army's hero, to fire a disembark event:

    mov rax, [r15+534h]     ; controller.mSelectedArmy  (can be null during the AI turn)
    mov rbx, [rax+618h]     ; .hero  -> access violation reading 0x618

The "army boards a ship" branch a few lines later does the same lookup *with* a null check;
this branch simply lacks it. The tool redirects those two instructions to a small code stub
that performs the same reads but jumps to the game's own "no hero" path when either pointer
is null. The only behavioural difference is that the disembark event for the selected hero
is skipped in exactly the case that used to crash.

## Limitations

- Tested only on the Ubisoft Connect edition, v2.2.1, 64-bit executable, Windows 11.
  The Steam edition is untested (it should work if the code is the same, and the tool does
  nothing otherwise). The 32-bit executable is not supported.
- Some antivirus programs dislike any tool that writes to another process's memory. The
  script is plain text – read it before running if in doubt.
- Unofficial; not affiliated with or endorsed by Ubisoft or Limbic Entertainment. Use at your
  own risk and keep a backup of your saves.
