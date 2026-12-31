import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows side of what agents can see and do, like the Mac's Accessibility
/// path: the window in front as named elements (UI Automation), pressing or
/// focusing one by its number without the pointer, the open windows, and
/// how long the owner has been idle. PowerShell runs only while an agent
/// asks; nothing stays running.
abstract final class WinUia {
  // --- idle: GetLastInputInfo ----------------------------------------------
  static double idleSeconds() {
    if (!Platform.isWindows) return 1e9;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final getLast = user32.lookupFunction<Int32 Function(Pointer<Uint32>),
          int Function(Pointer<Uint32>)>('GetLastInputInfo');
      final tick = kernel32.lookupFunction<Uint32 Function(), int Function()>('GetTickCount');
      final info = calloc<Uint32>(2); // LASTINPUTINFO { cbSize, dwTime }
      try {
        info[0] = 8;
        if (getLast(info) == 0) return 1e9;
        return ((tick() - info[1]) & 0xffffffff) / 1000.0;
      } finally {
        calloc.free(info);
      }
    } catch (_) {
      return 1e9;
    }
  }

  // --- UI Automation through one small script -------------------------------
  static const _script = r'''
param([string]$Mode = 'read', [int]$Ref = 0)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public class HpW {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
}
"@
$A = [System.Windows.Automation.AutomationElement]
$h = [HpW]::GetForegroundWindow()
$sb = New-Object System.Text.StringBuilder 512
[void][HpW]::GetWindowText($h, $sb, 512)
$root = $A::FromHandle($h)
$app = ''
try { $app = (Get-Process -Id $root.Current.ProcessId).ProcessName } catch {}
$kinds = @{ 'Button'='button'; 'SplitButton'='button'; 'MenuItem'='menu item'; 'MenuBar'='menu';
  'Menu'='menu'; 'CheckBox'='checkbox'; 'RadioButton'='option'; 'Edit'='field'; 'Document'='field';
  'ComboBox'='field'; 'Hyperlink'='link'; 'TabItem'='tab'; 'Text'='text'; 'ListItem'='row';
  'TreeItem'='row'; 'DataItem'='cell'; 'Image'='image'; 'Slider'='slider' }
$walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
$q = New-Object System.Collections.Queue
$q.Enqueue($root)
$items = New-Object System.Collections.ArrayList
$els = New-Object System.Collections.ArrayList
$n = 0
$stop = (Get-Date).AddSeconds(3)
while ($q.Count -gt 0 -and $items.Count -lt 300 -and $n -lt 5000 -and (Get-Date) -lt $stop) {
  $e = $q.Dequeue(); $n++
  try { $c = $e.Current } catch { continue }
  try { $k = $e.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition) } catch { $k = @() }
  $ct = $c.ControlType.ProgrammaticName -replace '^ControlType\.', ''
  $kind = $kinds[$ct]
  if (-not $kind -or $c.IsOffscreen) { foreach ($x in $k) { $q.Enqueue($x) }; continue }
  $r = $c.BoundingRectangle
  if ($r.Width -lt 3 -or $r.Height -lt 3) { foreach ($x in $k) { $q.Enqueue($x) }; continue }
  $name = ($c.Name + '').Trim()
  $value = $null
  try { $vp = $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern); $value = $vp.Current.Value } catch {}
  if ($c.ControlType -eq [System.Windows.Automation.ControlType]::Edit -and $c.IsPassword) { $value = ''; $kind = 'password field' }
  if (-not $name -and $kind -ne 'field' -and $kind -ne 'password field') { $name = $value }
  if (-not $name -and $kind -ne 'field' -and $kind -ne 'password field') { foreach ($x in $k) { $q.Enqueue($x) }; continue }
  [void]$els.Add($e)
  $it = [ordered]@{ kind = $kind; name = $name; x = $r.X; y = $r.Y; w = $r.Width; h = $r.Height; ref = $els.Count }
  if ($value -and ($kind -eq 'field')) { $it.value = $value }
  if (-not $c.IsEnabled) { $it.off = $true }
  if ($c.HasKeyboardFocus) { $it.focused = $true }
  try { $tp = $e.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern); $it.on = ($tp.Current.ToggleState -eq 'On') } catch {}
  [void]$items.Add($it)
  if ($Mode -ne 'read' -and $els.Count -ge $Ref) { break }
  if ($ct -ne 'MenuItem') { foreach ($x in $k) { $q.Enqueue($x) } }
}
if ($Mode -eq 'read') {
  [ordered]@{ app = $app; window = $sb.ToString(); items = $items; more = ($q.Count -gt 0) } | ConvertTo-Json -Depth 4 -Compress
  exit 0
}
if ($Ref -lt 1 -or $Ref -gt $els.Count) { 'stale'; exit 0 }
$e = $els[$Ref - 1]
try {
  if ($Mode -eq 'focus') { $e.SetFocus(); 'ok'; exit 0 }
  foreach ($p in @([System.Windows.Automation.InvokePattern]::Pattern, [System.Windows.Automation.TogglePattern]::Pattern,
      [System.Windows.Automation.SelectionItemPattern]::Pattern, [System.Windows.Automation.ExpandCollapsePattern]::Pattern)) {
    $o = $null
    if ($e.TryGetCurrentPattern($p, [ref]$o)) {
      if ($o -is [System.Windows.Automation.InvokePattern]) { $o.Invoke() }
      elseif ($o -is [System.Windows.Automation.TogglePattern]) { $o.Toggle() }
      elseif ($o -is [System.Windows.Automation.SelectionItemPattern]) { $o.Select() }
      else { $o.Expand() }
      'ok'; exit 0
    }
  }
  'unsupported'
} catch { 'unsupported' }
''';

  static File? _file;
  static Future<String> _run(List<String> args) async {
    final f = _file ??= File('${Directory.systemTemp.path}\\hostpocket-uia.ps1')
      ..writeAsStringSync(_script);
    final r = await Process.run('powershell', [
      '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
      '-File', f.path, ...args,
    ]).timeout(const Duration(seconds: 12));
    return '${r.stdout}'.trim();
  }

  /// The window in front, in the same shape as the Mac's reader.
  static Future<Map<String, dynamic>> elements() async {
    try {
      final out = await _run(['-Mode', 'read']);
      final m = (jsonDecode(out) as Map).cast<String, dynamic>();
      final items = m['items'];
      // One item comes back as an object, not a list.
      m['items'] = items is List ? items : (items == null ? const [] : [items]);
      return m;
    } catch (_) {
      return {'error': 'none', 'items': const []};
    }
  }

  /// press / focus element [ref] of a fresh read: "ok", "stale", "unsupported".
  static Future<String> act(int ref, String action) async {
    try {
      final out = await _run(['-Mode', action == 'focus' ? 'focus' : 'press', '-Ref', '$ref']);
      return const {'ok', 'stale', 'unsupported'}.contains(out) ? out : 'unsupported';
    } catch (_) {
      return 'unsupported';
    }
  }
}
