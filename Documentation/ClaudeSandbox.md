# Claude Sandbox

Lets Claude use a computer (Claude desktop app, computer use) on its own virtual desktop while you keep working on yours.

## Why a sandbox, not just another desktop

Windows virtual desktops share one mouse, one keyboard and one screen. Computer use works by taking screenshots and clicking, so on a plain second desktop Claude would see and click whatever *you* are looking at. Claude Sandbox runs Claude in **Windows Sandbox** instead: a separate, throwaway Windows with its own mouse, keyboard and screen. Its window sits on a desktop named **Claude**, so it's one hotkey away and out of your way.

## Requirements

- Windows 10/11 **Pro, Enterprise or Education** (Windows Home has no Windows Sandbox)
- Windows Sandbox turned on: the script offers to do it (needs admin rights once, and a restart). Virtualization must be on in the BIOS/UEFI.
- Windows VD Helper running, for the "Claude" desktop (needs Windows 11 24H2 or later to create it). Without it, the sandbox still starts, on your current desktop.

## Use it

1. Optional, once: download the Claude desktop installer from [claude.com/download](https://claude.com/download) and save it in `%USERPROFILE%\ClaudeSandbox\Setup\Installer`. The sandbox then installs it by itself each time; otherwise it opens the download page.
2. Double-click **ClaudeSandbox.cmd** (or **Claude Sandbox** in the Start menu, after Install.cmd).
3. On the Claude desktop: sign in to Claude, turn on **Computer use** in its Settings, and give it a task.
4. Go back to work: `Ctrl + Alt + ~` returns to the desktop you came from, `Ctrl + Alt + <number>` peeks at the Claude desktop.

Keep the sandbox window open and not minimized while Claude works. Closing it wipes the sandbox, sign-in included.

## Files

`%USERPROFILE%\ClaudeSandbox` holds the only folders the sandbox can see:

| Folder | In the sandbox | For |
|---|---|---|
| `Inbox` | `C:\Claude\Inbox`, read-only | files you give Claude |
| `Outbox` | `C:\Claude\Outbox`, read-write | files Claude gives back |
| `Setup` | `C:\Claude\Setup`, read-only | the sandbox's start script and `Installer` folder (rewritten on every start) |

The rest of your computer (files, apps, signed-in accounts) is not visible in the sandbox. The sandbox has internet access (Claude needs it), so treat anything you put in `Inbox` as something Claude can send out.

## Options

Pass them to ClaudeSandbox.cmd, e.g. `ClaudeSandbox.cmd -Background -MemoryMB 12288`:

| Option | Default | What it does |
|---|---|---|
| `-Background` | off | Stay on your desktop instead of going to the Claude desktop |
| `-Clipboard` | off | Share the clipboard with the sandbox (handy for pasting a task, but then whatever you copy is readable inside it) |
| `-MemoryMB` | 8192 | The sandbox's memory |
| `-DesktopName` | Claude | The desktop the sandbox goes to (created if it doesn't exist) |
| `-Root` | `%USERPROFILE%\ClaudeSandbox` | Where Inbox, Outbox and Setup are |

Running it while the sandbox is open moves the sandbox window back to the Claude desktop (only one sandbox can run at a time).

## How it works

`Scripts\claude-sandbox.ps1` writes `Claude.wsb` (a Windows Sandbox configuration: the mapped folders above, networking, vGPU, clipboard, a logon script) and starts it. Through the app's control channel (`WindowsVirtualDesktopHelper.exe --send`) it finds or creates the Claude desktop, waits for the sandbox window (process `WindowsSandbox*` or title "Windows Sandbox") and moves it there.

## Troubleshooting

- **The window isn't moved**: the script waits up to 2 minutes. Move it yourself with `Ctrl + Shift + Win + Right` or the tray menu, and check the window's process name in the tray panel (the script looks for `WindowsSandbox*`).
- **The Claude installer fails in the sandbox**: the reason is added to `Read me.txt` on the sandbox's desktop. Download and install it from the browser in the sandbox instead.
- **Claude's screenshots are black or stale while you're on another desktop**: Windows may stop drawing the sandbox when its window isn't visible. Leave the Claude desktop on a second monitor, or peek at it now and then.
