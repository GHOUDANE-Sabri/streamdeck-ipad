$ErrorActionPreference = 'Continue'
$PSVersionTable.PSVersion.ToString(); (Get-CimInstance Win32_OperatingSystem).Caption
"session interactive: $([Environment]::UserInteractive) id $((Get-Process -Id $PID).SessionId)"
New-Item resultats -ItemType Directory -Force | Out-Null
$d = Join-Path $env:TEMP 'Stream Deck é'; New-Item $d -ItemType Directory -Force | Out-Null
Copy-Item serveur.ps1, page.html, icones.js, qr.js, icone.png, touches-depart.json, version.json, Lancer.cmd $d
$p = Start-Process powershell.exe -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File serveur.ps1 -SansEditeur' -WorkingDirectory $d -PassThru -RedirectStandardOutput resultats\sortie.txt -RedirectStandardError resultats\erreurs.txt -WindowStyle Hidden
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt 60) { try { $t = New-Object Net.Sockets.TcpClient('127.0.0.1', 8765); $t.Close(); break } catch { Start-Sleep -Milliseconds 300 } }
"demarre en $($sw.Elapsed.TotalSeconds) s"
Start-Sleep 12
$k = [IO.File]::ReadAllText((Join-Path $d 'cle.txt')).Trim()
$u = 'http://127.0.0.1:8765'
function Get-U($m, $r) { $s = '?'; if ($r.Contains('?')) { $s = '&' }
    try { $x = Invoke-WebRequest "$u$r${s}k=$k" -Method $m -UseBasicParsing -TimeoutSec 15; "$m $r -> $($x.StatusCode) $(([string]$x.Content).Substring(0, [Math]::Min(700, ([string]$x.Content).Length)))" }
    catch { $q = $_.Exception.Response; $b = ''; if ($q) { $b = (New-Object IO.StreamReader($q.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd() }; "$m $r -> ERREUR $([int]$q.StatusCode) $b" } }
Get-U GET '/etat'; Get-U GET '/infos'; Get-U GET '/deezer/recherche?genre=track&q=stromae'; Get-U GET '/pochette'
$c = (Invoke-WebRequest "$u/config?k=$k" -UseBasicParsing).Content
try { "POST /config -> " + (Invoke-WebRequest "$u/config?k=$k" -Method POST -Body ([Text.Encoding]::UTF8.GetBytes($c)) -UseBasicParsing).Content } catch { "POST /config $_" }
foreach ($id in 't10', 't9', 't5', 't3', 'audio1', 't13', 't8', 't1', 't7', 'win14') { Get-U POST "/action/$id"; Start-Sleep -Milliseconds 1200 }
Start-Sleep 4
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; "ecran $b"
try { $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\resultats\ecran.png") } catch { "capture $_" }
Get-Process | Where-Object MainWindowTitle | ForEach-Object { "fenetre: $($_.ProcessName) | $($_.MainWindowTitle)" }
Get-U GET '/etat'
"--- sortie"; Get-Content resultats\sortie.txt; "--- erreurs"; Get-Content resultats\erreurs.txt
Stop-Process -Id $p.Id -Force
exit 0
