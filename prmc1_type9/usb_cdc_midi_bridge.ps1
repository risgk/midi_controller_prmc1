# Serial (raw MIDI bytes, e.g. "PicoRuby CDC MIDI") -> Windows MIDI Out bridge (one way)
# Usage: powershell -ExecutionPolicy Bypass -File .\usb_cdc_midi_bridge.ps1 -MidiOut loopMIDI
#   -MidiOut: a part of the name of the MIDI Out port (without it, the ports are listed)
#             Names separated by ; are tried in order, e.g. "Default App Loopback (A);loopMIDI"
#   -Port: e.g. COM17 (without it, "PicoRuby CDC MIDI" of R2P2 is found automatically)
#   -ShowMessages: prints the messages except for Clock
param(
  [string]$Port = '',
  [string]$MidiOut = '',
  [switch]$ShowMessages
)
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class MidiStreamParser {
  int status = 0, need = 0;
  List<byte> data = new List<byte>();
  List<byte> sysex = null;

  public List<byte[]> Parse(byte[] buf, int count) {
    List<byte[]> result = new List<byte[]>();
    for (int i = 0; i < count; i++) {
      byte b = buf[i];
      if (b >= 0xF8) {                       // System Real-Time: may come anywhere
        if (b != 0xF9 && b != 0xFD) result.Add(new byte[] { b });
      } else if (b >= 0x80) {
        if (b == 0xF7 && sysex != null) { sysex.Add(b); result.Add(sysex.ToArray()); }
        sysex = null; data.Clear(); status = 0; need = 0;
        if (b < 0xF0) { status = b; need = (b >= 0xC0 && b <= 0xDF) ? 1 : 2; }
        else if (b == 0xF0) { sysex = new List<byte>(); sysex.Add(b); }
        else if (b == 0xF1 || b == 0xF3) { status = b; need = 1; }
        else if (b == 0xF2) { status = b; need = 2; }
        else if (b == 0xF6) { result.Add(new byte[] { b }); }
      } else if (sysex != null) {
        if (sysex.Count < 65536) sysex.Add(b);
      } else if (status != 0) {              // data without status is ignored
        data.Add(b);
        if (data.Count == need) {
          byte[] m = new byte[need + 1];
          m[0] = (byte)status;
          data.CopyTo(m, 1);
          result.Add(m);
          data.Clear();
          if (status >= 0xF0) status = 0;    // running status is for channel messages only
        }
      }
    }
    return result;
  }
}

public static class WinMidiOut {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct Caps {
    public ushort mid, pid; public uint version;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name;
    public ushort technology, voices, notes, channelMask; public uint support;
  }
  [StructLayout(LayoutKind.Sequential, Pack = 1)]
  struct Header {
    public IntPtr data; public uint length, recorded; public IntPtr user; public uint flags;
    public IntPtr next, reserved; public uint offset;
    [MarshalAs(UnmanagedType.ByValArray, SizeConst = 8)] public IntPtr[] reserved2;
  }
  [DllImport("winmm.dll")] static extern uint midiOutGetNumDevs();
  [DllImport("winmm.dll", CharSet = CharSet.Unicode, EntryPoint = "midiOutGetDevCapsW")]
  static extern uint midiOutGetDevCaps(UIntPtr id, out Caps caps, uint size);
  [DllImport("winmm.dll")] static extern uint midiOutOpen(out IntPtr h, uint id, IntPtr cb, IntPtr inst, uint flags);
  [DllImport("winmm.dll")] static extern uint midiOutClose(IntPtr h);
  [DllImport("winmm.dll")] static extern uint midiOutShortMsg(IntPtr h, uint msg);
  [DllImport("winmm.dll")] static extern uint midiOutPrepareHeader(IntPtr h, IntPtr hdr, uint size);
  [DllImport("winmm.dll")] static extern uint midiOutUnprepareHeader(IntPtr h, IntPtr hdr, uint size);
  [DllImport("winmm.dll")] static extern uint midiOutLongMsg(IntPtr h, IntPtr hdr, uint size);

  static IntPtr handle = IntPtr.Zero;

  public static string[] Names() {
    string[] names = new string[midiOutGetNumDevs()];
    for (uint i = 0; i < names.Length; i++) {
      Caps c;
      names[i] = midiOutGetDevCaps(new UIntPtr(i), out c, (uint)Marshal.SizeOf(typeof(Caps))) == 0 ? c.name : "";
    }
    return names;
  }
  public static uint Open(int id) { return midiOutOpen(out handle, (uint)id, IntPtr.Zero, IntPtr.Zero, 0); }
  public static void Close() { if (handle != IntPtr.Zero) { midiOutClose(handle); handle = IntPtr.Zero; } }

  // Returns 0 or the error code of Windows
  public static uint Send(byte[] m) {
    if (m[0] != 0xF0) {
      uint packet = 0;                       // the unused bytes must be 0
      for (int i = 0; i < m.Length; i++) packet |= (uint)m[i] << (8 * i);
      return midiOutShortMsg(handle, packet);
    }
    uint size = (uint)Marshal.SizeOf(typeof(Header));
    IntPtr data = Marshal.AllocHGlobal(m.Length), hdr = Marshal.AllocHGlobal((int)size);
    Marshal.Copy(m, 0, data, m.Length);
    Header h = new Header();
    h.data = data; h.length = (uint)m.Length; h.reserved2 = new IntPtr[8];
    Marshal.StructureToPtr(h, hdr, false);
    uint r = midiOutPrepareHeader(handle, hdr, size);
    if (r == 0) {
      r = midiOutLongMsg(handle, hdr, size);
      int retry = 0;
      while (midiOutUnprepareHeader(handle, hdr, size) == 65) {   // MIDIERR_STILLPLAYING
        if (++retry > 1000) return 65;       // the memory is still in use, so it is not freed
        System.Threading.Thread.Sleep(1);
      }
    }
    Marshal.FreeHGlobal(hdr); Marshal.FreeHGlobal(data);
    return r;
  }
}
'@

if ($env:BRIDGE_TEST) { return }

$names = [WinMidiOut]::Names()
$id = -1
foreach ($candidate in $MidiOut.Split(';')) {
  $candidate = $candidate.Trim()
  if ($candidate -eq '') { continue }
  for ($i = 0; $i -lt $names.Length -and $id -lt 0; $i++) {
    if ($names[$i].IndexOf($candidate, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
    $r = [WinMidiOut]::Open($i)
    if ($r -eq 0) { $id = $i } else { Write-Host "Cannot open MIDI Out '$($names[$i])': error $r" }
  }
  if ($id -ge 0) { break }
}
if ($id -lt 0) {
  if ($MidiOut -ne '') { Write-Host "No MIDI Out port of '$MidiOut' is available. If you use loopMIDI, start loopMIDI first" }
  else { Write-Host 'No MIDI Out port is specified. Use start_usb_cdc_midi_bridge.bat, or -MidiOut' }
  Write-Host 'MIDI Out ports:'
  $names | ForEach-Object { Write-Host "  $_" }
  exit 1
}

Write-Host "MIDI Out: $($names[$id])   (Ctrl+C to quit)"
# What is sent to the side A of the loopback of Windows comes out of the side B
if ($names[$id] -match 'Loopback \(A\)') {
  Write-Host "Select '$($names[$id].Replace('(A)', '(B)'))' in MIDI In of the synthesizer"
} elseif ($names[$id] -match 'loopMIDI') {
  Write-Host "Select '$($names[$id])' in MIDI In of the synthesizer"
}

function Stop-AllNotes {
  for ($ch = 0; $ch -lt 16; $ch++) { [void][WinMidiOut]::Send([byte[]]@((0xB0 + $ch), 123, 0)) }
}

# Returns the COM port of the CDC interface 2 (MI_04) of R2P2, or '' if it is not connected
function Find-MidiPort {
  $found = @(Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%(COM%'" |
    Where-Object { $_.DeviceID -match 'VID_16C0&PID_40[0-9A-F]{2}&MI_04' } |
    ForEach-Object { if ($_.Name -match '\((COM\d+)\)') { $Matches[1] } })
  if ($found.Count -gt 1) { Write-Host "Found $($found -join ', '): using $($found[0]) (use -Port to choose)" }
  if ($found.Count -gt 0) { return $found[0] }
  return ''
}

$errors = 0
$buf = New-Object byte[] 4096
$waiting = $false
try {
  while ($true) {
    $portName = $Port
    if ($portName -eq '') { $portName = Find-MidiPort }   # each time, as the number may change
    if ($portName -eq '') {
      if (-not $waiting) { Write-Host 'Waiting for PRMC-1 (PicoRuby CDC MIDI) to be connected'; $waiting = $true }
      Start-Sleep -Milliseconds 1000
      continue
    }
    $serial = New-Object System.IO.Ports.SerialPort $portName, 115200
    $serial.DtrEnable = $true
    $serial.ReadTimeout = 500
    $parser = New-Object MidiStreamParser
    $received = $false
    try {
      $serial.Open()
      $waiting = $false
      Write-Host "$portName opened"
      while ($true) {
        # waits for data here (not by Start-Sleep, whose resolution is about 15 ms)
        try { $n = $serial.Read($buf, 0, $buf.Length) } catch [TimeoutException] { continue }
        if (-not $received) { $received = $true; Write-Host 'Receiving' }
        foreach ($m in $parser.Parse($buf, $n)) {
          if ($ShowMessages -and $m[0] -ne 0xF8) { Write-Host ([BitConverter]::ToString($m)) }
          $r = [WinMidiOut]::Send($m)
          if ($r -ne 0) {
            $errors++
            if ($errors -le 10 -or $errors % 1000 -eq 0) {
              Write-Host "MIDI Out error $r ($errors times): $([BitConverter]::ToString($m, 0, [Math]::Min($m.Length, 16)))"
            }
          }
        }
      }
    } catch {
      if (-not $waiting) { Write-Host "$portName is not available, retrying: $($_.Exception.Message)"; $waiting = $true }
      if ($received) { Stop-AllNotes }
    } finally {
      try { $serial.Dispose() } catch { }
    }
    Start-Sleep -Milliseconds 1000
  }
} finally {
  Stop-AllNotes
  [WinMidiOut]::Close()
}
