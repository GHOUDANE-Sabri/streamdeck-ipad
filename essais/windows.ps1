# Essais du serveur sur un vrai Windows, avec Windows PowerShell 5.1
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false; $ErrorActionPreference = 'Continue'; $ProgressPreference = 'SilentlyContinue'
$script:rates = 0
function Verif([string]$nom, $ok, $detail = '') { if ($ok) { "OK    $nom $detail" } else { $script:rates++; "RATE  $nom $detail" } }
function Attendre-Port([int]$s = 60) { $w = [Diagnostics.Stopwatch]::StartNew(); while ($w.Elapsed.TotalSeconds -lt $s) { try { (New-Object Net.Sockets.TcpClient('127.0.0.1', 8765)).Close(); return $w.Elapsed.TotalSeconds } catch { Start-Sleep -Milliseconds 300 } }; return -1 }
function Serveurs { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*serveur.ps1*' }) }
function Arreter { Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*Demarrage.ps1*' -or $_.CommandLine -like '*Lancer.cmd*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Serveurs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep 1 }
$u = 'http://127.0.0.1:8765'
function Appel($m, $r, $corps) { $s = '?'; if ($r.Contains('?')) { $s = '&' }; $p = @{ Uri = "$u$r${s}k=$k"; Method = $m; UseBasicParsing = $true; TimeoutSec = 20 }; if ($corps) { $p.Body = [Text.Encoding]::UTF8.GetBytes($corps) }
    try { $x = Invoke-WebRequest @p; @{ code = $x.StatusCode; texte = [Text.Encoding]::UTF8.GetString($x.RawContentStream.ToArray()); octets = $x.RawContentStream.ToArray() } }
    catch { $q = $_.Exception.Response; $b = "$_"; if ($q) { $f = $q.GetResponseStream(); $f.Position = 0; $b = (New-Object IO.StreamReader($f, [Text.Encoding]::UTF8)).ReadToEnd() }; @{ code = [int]$q.StatusCode; texte = $b } } }

$d = Join-Path $env:TEMP 'Stream Deck é & co'; New-Item $d -ItemType Directory -Force | Out-Null
Copy-Item serveur.ps1, page.html, icones.js, qr.js, icone.png, touches-depart.json, version.json, Lancer.cmd $d
Get-ChildItem $d | ForEach-Object { Set-Content -LiteralPath $_.FullName -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" }

'== 1. Lancement par double-clic sur Lancer.cmd'
$env:SDK_DEMARRAGE = '1'
# cmd.exe directement : un fichier telecharge ouvrirait la fenetre d'avertissement de Windows
Start-Process cmd.exe -ArgumentList '/c Lancer.cmd' -WorkingDirectory $d -WindowStyle Minimized
Verif 'le serveur repond' ((Attendre-Port) -ge 0)
$env:SDK_DEMARRAGE = ''; Start-Sleep 14
$k = [IO.File]::ReadAllText((Join-Path $d 'cle.txt')).Trim()
$e = (Appel GET '/etat').texte | ConvertFrom-Json; $i = (Appel GET '/infos').texte | ConvertFrom-Json
Verif 'mesures' ($e.ram -gt 0 -and $null -ne $e.cpu -and $e.allume -ge 0) "cpu $($e.cpu) ram $($e.ram) descente $($e.descente) allume $($e.allume) min batterie $($e.batterie)"
Verif 'infos' ($i.apps.Count -gt 5 -and $i.adresses.Count -ge 1 -and $i.demarrage) "applis $($i.apps.Count) adresses $($i.adresses.Count) demarrage $($i.demarrage) fixe $($i.fixe -replace '\?k=.*')"
Verif 'marque de telechargement levee' (-not (Get-Item -LiteralPath (Join-Path $d 'Lancer.cmd') -Stream Zone.Identifier -ErrorAction SilentlyContinue))
"son precis : $($i.son)  $((Appel GET '/son').texte)"
$r = Appel POST '/action/t5'; "muet : $($r.code) $($r.texte)"

'== 2. Texte, suite, icones'
$c = (Appel GET '/config').texte | ConvertFrom-Json
$bloc = @($i.apps | Where-Object { $_.nom -like 'Notepad*' })[0]; "bloc-notes : $($bloc.id)"
function Touche($id, $type, $v) { [pscustomobject]@{ id = $id; nom = $id; icone = 'zap'; couleur = '#8fa3bd'; type = $type; valeur = $v } }
$c.pages[0].boutons[0] = Touche 'e1' 'texte' "Été à 5 € 😀`nligne 2"
$c.pages[0].boutons[1] = Touche 'e2' 'suite' "commande:bloc-notes`npause:4000`ntexte:Bonjour : suite`nraccourci:enter`ntexte:fin"
if ($bloc) { $c.pages[0].boutons[2] = Touche 'e3' 'app' $bloc.id }
$r = Appel POST '/config' (ConvertTo-Json $c -Depth 8); Verif 'enregistrer' ($r.code -eq 200) $r.texte
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
function Lire-Bloc { $A = [Windows.Automation.AutomationElement]; foreach ($p in Get-Process notepad -ErrorAction SilentlyContinue) { $f = $A::FromHandle($p.MainWindowHandle); foreach ($x in $f.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) { try { $t = $x.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern); return $t.DocumentRange.GetText(-1) } catch { } } } }
$r = Appel POST '/action/e2'; Start-Sleep 7; $t = Lire-Bloc; Verif 'suite : bloc-notes puis texte' ($t -match 'Bonjour : suite' -and $t -match 'fin') "[$t]"
$r = Appel POST '/action/e1'; Start-Sleep 2; $t = Lire-Bloc; Verif 'texte accentue' ($t.Contains('Été à 5 €') -and $t.Contains('ligne 2')) "[$t]"
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force
$r = Appel GET '/icone-app/e3'; Add-Type -AssemblyName System.Drawing
if ($r.code -eq 200) { $b = New-Object Drawing.Bitmap (New-Object IO.MemoryStream(, $r.octets)); $vu = 0; $vide = 0; for ($x = 0; $x -lt 96; $x += 4) { for ($y = 0; $y -lt 96; $y += 4) { if ($b.GetPixel($x, $y).A -eq 0) { $vide++ } else { $vu++ } } }; Verif 'icone d''appli' ($vu -gt 50 -and $vide -gt 20) "pleins $vu vides $vide"; "ICONE64 $([Convert]::ToBase64String($r.octets))" } else { Verif 'icone d''appli' $false "$($r.code) $($r.texte)" }

'== 3. Pare-feu'
"avant : $($i.parefeu)"
$r = Appel POST '/parefeu'; "demande : $($r.texte)"; Start-Sleep 14
Get-NetFirewallRule -DisplayName 'Stream Deck iPad' -ErrorAction SilentlyContinue | ForEach-Object { "regle : $($_.Enabled) $($_.Action) $($_.Profile)" }
$i = (Appel GET '/infos').texte | ConvertFrom-Json; Verif 'autorisation reconnue' ($i.parefeu -eq 'ouvert') $i.parefeu

'== 4. Relance Deezer, imitee avec Edge'
(Appel GET '/diagnostic').texte
'== 5. Lancement cache, comme au demarrage de Windows'
Arreter; Verif 'arrete' ((Serveurs).Count -eq 0)
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Stream Deck iPad.lnk'; Verif 'raccourci cree' (Test-Path $lnk)
$avant = @(Get-Process | Where-Object MainWindowHandle -ne 0 | ForEach-Object Id)
Invoke-Item $lnk; $s = Attendre-Port; Verif 'demarre par le raccourci' ($s -ge 0) "$s s"; Start-Sleep 4
$neuf = @(Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $avant -notcontains $_.Id } | ForEach-Object { "$($_.ProcessName) [$($_.MainWindowTitle)]" }); Verif 'aucune fenetre' ($neuf.Count -eq 0) ($neuf -join ', ')
Serveurs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 7; $s = Attendre-Port 25; Verif 'relance seul apres un plantage' ($s -ge 0) "$s s"
$r = Appel POST '/demarrage?actif=0'; Verif 'lancement automatique coupe' (-not (Test-Path $lnk)) $r.texte
Start-Sleep 2; '--- journal'; Get-Content (Join-Path $d 'journal.txt') -Encoding UTF8
Arreter
"== $script:rates essai(s) rate(s)"
exit $script:rates
