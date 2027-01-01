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
# Doublure de l'appli Deezer : une page Edge avec les memes sortes de boutons
@'
<!DOCTYPE html><meta charset="utf-8"><title>Faux Deezer</title><body style="margin:0;font:20px sans-serif"><h1>Page du titre</h1>
<button style="width:200px;height:60px" onclick="jouer()">Écouter</button><button>Ajouter</button>
<div style="position:fixed;bottom:0"><button style="width:300px;height:70px" onclick="document.title='MAUVAIS BOUTON'">Lecture</button></div>
<script>function jouer(){var n=8000*60,b=new ArrayBuffer(44+n),v=new DataView(b);function s(o,t){for(var i=0;i<t.length;i++)v.setUint8(o+i,t.charCodeAt(i))}
s(0,'RIFF');v.setUint32(4,36+n,true);s(8,'WAVEfmt ');v.setUint32(16,16,true);v.setUint16(20,1,true);v.setUint16(22,1,true);v.setUint32(24,8000,true);v.setUint32(28,8000,true);v.setUint16(32,1,true);v.setUint16(34,8,true);s(36,'data');v.setUint32(40,n,true);for(var i=0;i<n;i++)v.setUint8(44+i,128+40*Math.sin(i/3));
var c=document.createElement('canvas');c.width=c.height=300;var g=c.getContext('2d');g.fillStyle='#b493f5';g.fillRect(0,0,300,300);
var a=new Audio(URL.createObjectURL(new Blob([b],{type:'audio/wav'})));a.play().then(function(){document.title='JOUE';navigator.mediaSession.metadata=new MediaMetadata({title:'Été indien',artist:'Joe',artwork:[{src:c.toDataURL('image/png'),sizes:'300x300',type:'image/png'}]});
navigator.mediaSession.setActionHandler('seekto',function(e){a.currentTime=e.seekTime});}).catch(function(e){document.title='ERREUR '+e});}</script>
'@ | Set-Content C:\faux.html -Encoding UTF8
$sv = [IO.File]::ReadAllText("$d\serveur.ps1").Replace('Start-Process "deezer://$chemin"', "Start-Process msedge -ArgumentList '--no-first-run --no-default-browser-check --autoplay-policy=no-user-gesture-required --user-data-dir=C:\edge --app=file:///C:/faux.html'").Replace("`$appliDeezer = 'Deezer'", "`$appliDeezer = 'msedge'").Replace("(Trouver-App 'Deezer*') -or (Test-Path", '$true -or (Test-Path')
[IO.File]::WriteAllText("$d\serveur.ps1", $sv, (New-Object Text.UTF8Encoding $true))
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
Add-Type -Namespace T -Name R -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n); [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);'
Add-Type -Namespace T -Name W -MemberDefinition '[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int p); [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr a, IntPtr b, string c, string t); [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, int m, IntPtr w, System.Text.StringBuilder t);'
function Devant { $p = 0; [void][T.W]::GetWindowThreadProcessId([T.W]::GetForegroundWindow(), [ref]$p); (Get-Process -Id $p).ProcessName }
# Windows 11 ouvre de lui-meme un terminal WSL sur le PC d'essai
function Calmer { $z = @(Get-Process WindowsTerminal, wsl, OneDrive -ErrorAction SilentlyContinue | Where-Object { 'wsl', 'OneDrive' -contains $_.ProcessName -or $_.MainWindowTitle -like '*wsl*' }); if ($z) { $z | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 1; if ($np) { $null = Appel POST "/fenetre?id=$($np.id)"; Start-Sleep 1 } } }
function Lire-Bloc { foreach ($p in Get-Process notepad -ErrorAction SilentlyContinue) { $h = [T.W]::FindWindowEx($p.MainWindowHandle, [IntPtr]::Zero, 'Edit', $null); if ($h -ne [IntPtr]::Zero) { $b = New-Object Text.StringBuilder 4000; [void][T.W]::SendMessage($h, 13, [IntPtr]4000, $b); return $b.ToString() }
    # Le Bloc-notes du Store n'a pas de champ Edit : on passe par l'accessibilite
    try { $e = [Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle).FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Document))); if ($e) { return $e.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern).DocumentRange.GetText(4000) } } catch { "lecture : $_" } }; return '' }
function Attendre-Bloc($motif) { for ($x = 0; $x -lt 20; $x++) { $t = "$(Lire-Bloc)"; if ($t -match $motif) { break }; Start-Sleep -Milliseconds 500 }; return $t }
foreach ($q in Get-Process PickerHost, WWAHost -ErrorAction SilentlyContinue) { "fenetre du systeme fermee : [$($q.MainWindowTitle)] $($q.ProcessName)"; Stop-Process -Id $q.Id -Force -ErrorAction SilentlyContinue }
# Le navigateur et le Bloc-notes du PC d'essai s'ouvrent tres lentement la premiere fois : on les laisse faire avant de commencer
for ($x = 0; $x -lt 45; $x++) { $nav = @(Get-Process msedge, firefox, chrome -ErrorAction SilentlyContinue | Where-Object MainWindowTitle); if ($nav) { break }; Start-Sleep 1 }
"navigateur : $($nav.ProcessName) apres $x s"; Start-Process notepad.exe; for ($x = 0; $x -lt 40; $x++) { Start-Sleep 1; if (@(Get-Process notepad -ErrorAction SilentlyContinue | Where-Object MainWindowTitle)) { break } }
"bloc-notes apres $x s"; Start-Sleep 3; Get-Process msedge, firefox, chrome, notepad, wsl, OneDrive, OneDriveSetup -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
$calme = 0; $av = ''; for ($x = 0; $x -lt 40 -and $calme -lt 8; $x++) { Start-Sleep 1; $n = Devant; if ($n -eq $av) { $calme++ } else { $calme = 0; $av = $n } }
"devant avant : $(Devant)"
Calmer; $chrono = [Diagnostics.Stopwatch]::StartNew(); $r = Appel POST '/action/e2'; $vu = ''; $suivi = @()
while ($chrono.Elapsed.TotalSeconds -lt 14) { $x = "$(Devant) / $((@(((Appel GET '/fenetres').texte | ConvertFrom-Json).fenetres) | ForEach-Object processus) -join ',')"; if ($x -ne $vu) { $vu = $x; $suivi += "$([int]$chrono.ElapsedMilliseconds) ms $x" }; Start-Sleep -Milliseconds 200 }
"devant suivi : $($suivi -join ' | ')"; Verif 'l''appli ouverte passe devant' ((Devant) -eq 'notepad') (Devant)
$t = Attendre-Bloc 'fin'; Verif 'suite : bloc-notes puis texte' ($t -match 'Bonjour : suite' -and $t -match 'fin') "[$t]"
Calmer; $np = @(((Appel GET '/fenetres').texte | ConvertFrom-Json).fenetres | Where-Object processus -eq 'notepad')[0]; if ($np) { $null = Appel POST "/fenetre?id=$($np.id)"; Start-Sleep 1 }; $r = Appel POST '/action/e1'; $t = Attendre-Bloc 'ligne 2'; Verif 'texte accentue' ($t.Contains('Été à 5 € 😀') -and $t.Contains('ligne 2')) "[$t]"
# Touches vues par un programme qui lit le code materiel, comme un jeu
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition 'using System; using System.Windows.Forms; public class Jeu : Form { public string Vu = ""; protected override bool ProcessCmdKey(ref Message m, Keys k) { return false; } protected override void WndProc(ref Message m) { if (m.Msg == 0x100 || m.Msg == 0x104) { Vu += (int)m.WParam + "/" + ((m.LParam.ToInt64() >> 16) & 0x1FF) + "/" + Environment.TickCount + " "; } if (m.Msg == 0x101 || m.Msg == 0x105) { Vu += "-" + (int)m.WParam + "/" + Environment.TickCount + " "; } base.WndProc(ref m); } }'
$jeu = New-Object Jeu; $jeu.Text = 'Faux jeu'; $jeu.TopMost = $true; $jeu.Show(); [void][T.R]::ShowWindow($jeu.Handle, 5); [void][T.R]::ShowWindow($jeu.Handle, 5); [void][T.R]::SetForegroundWindow($jeu.Handle); $jeu.Activate()
function Tourner($ms) { $z = [Diagnostics.Stopwatch]::StartNew(); while ($z.ElapsedMilliseconds -lt $ms) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 5 } }
$c2 = (Appel GET '/config').texte | ConvertFrom-Json; $c2.pages[0].boutons[6] = Touche 'g1' 'raccourci' 'z'; $c2.pages[0].boutons[7] = Touche 'g2' 'raccourci' 'up'; $c2.pages[0].boutons[8] = Touche 'g3' 'raccourci' 'f13'; $r = Appel POST '/config' (ConvertTo-Json $c2 -Depth 8)
$w = New-Object Net.WebClient; $null = $w.UploadStringTaskAsync("$u/fenetre?id=$($jeu.Handle.ToInt64())&k=$k", ''); Tourner 1500; "faux jeu devant : $(Devant)"
foreach ($g in 'g1', 'g2', 'g3') { $w = New-Object Net.WebClient; $null = $w.UploadStringTaskAsync("$u/action/${g}?k=$k", ''); Tourner 700 }
Verif 'touches lues par un jeu' ($jeu.Vu -match '90/44/' -and $jeu.Vu -match '38/328/' -and $jeu.Vu -match '124/100/') $jeu.Vu
$jeu.Close(); Calmer; if ($np) { $null = Appel POST "/fenetre?id=$($np.id)"; Start-Sleep 1 }
$r = Appel POST '/action/jeu11'; Verif 'Steam absent annonce clairement' ($r.code -eq 500 -and $r.texte -match 'Steam est introuvable') $r.texte
# Reglages de la derniere minute, relus par l'API officielle de Windows dans un autre programme
function Lire-Captures { powershell.exe -NoProfile -Command 'try { [void][Windows.Media.Capture.AppCaptureManager, Windows.Media.Capture, ContentType = WindowsRuntime]; $s = [Windows.Media.Capture.AppCaptureManager]::GetCurrentSettings(); \"$($s.IsAppCaptureEnabled) $($s.IsHistoricalCaptureEnabled) $($s.HistoricalBufferLength) $($s.HistoricalBufferLengthUnit)\" } catch { \"ERREUR $_\" }' }
$av = Lire-Captures; $r = Appel POST '/action/jeu1'; $ap = Lire-Captures
Verif 'derniere minute activee a la premiere pression' ($r.code -eq 200 -and $r.texte -match 'Relance ton jeu') "$($r.code) $($r.texte)"
Verif 'Windows a compris : 60 secondes' ($ap -eq 'True True 60 Seconds' -or $ap -match 'is not registered') "avant [$av] apres [$ap]"
$x = ((Appel GET '/etat').texte | ConvertFrom-Json).clip.n; $r = Appel POST '/action/jeu1'; Verif 'seconde pression demande la video' ($r.texte -match 'demand') $r.texte
# Une fausse video prouve que le bon dossier est surveille
$cv = Join-Path ([Environment]::GetFolderPath('MyVideos')) 'Captures'; New-Item $cv -ItemType Directory -Force | Out-Null; Set-Content "$cv\essai.mp4" 'x'; Start-Sleep 3
$q = ((Appel GET '/etat').texte | ConvertFrom-Json).clip; Verif 'video trouvee et annoncee' ($q.n -eq $x + 1 -and $q.ok) $q.texte; Remove-Item "$cv\essai.mp4"
# Faux lanceurs, avec les memes fichiers et les memes liens que les vrais
$vs = 'C:\Faux Steam'; $v2 = 'C:\Jeux é'; New-Item "$vs\steamapps", "$v2\steamapps", "$vs\appcache\librarycache\620\ab12" -ItemType Directory -Force | Out-Null
$u8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText("$vs\steamapps\libraryfolders.vdf", "`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"C:\\Faux Steam`"`n`t}`n`t`"1`"`n`t{`n`t`t`"path`"`t`t`"C:\\Jeux é`"`n`t}`n}", $u8)
function Acf($d, $id, $nom, $etat) { [IO.File]::WriteAllText("$d\steamapps\appmanifest_$id.acf", "`"AppState`"`n{`n`t`"appid`"`t`t`"$id`"`n`t`"name`"`t`t`"$nom`"`n`t`"StateFlags`"`t`t`"$etat`"`n}", $u8) }
Acf $vs 620 'Jeu Été \"2\"' 4; Acf $v2 730 'Autre disque' 6; Acf $vs 999 'En cours' 1026; Acf $vs 228980 'Steamworks Common Redistributables' 4
Copy-Item icone.png "$vs\appcache\librarycache\620\ab12\library_600x900.jpg"
New-Item HKCU:\Software\Valve\Steam -Force | Out-Null; Set-ItemProperty HKCU:\Software\Valve\Steam SteamPath 'c:/faux steam'
$ep = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'; New-Item $ep, 'C:\epic jeu' -ItemType Directory -Force | Out-Null; Copy-Item C:\Windows\System32\notepad.exe 'C:\epic jeu\jeu.exe'
function Item($f, $h) { [IO.File]::WriteAllText("$ep\$f.item", (ConvertTo-Json $h), $u8) }
Item a @{ AppName = 'Tuile'; DisplayName = 'Royaume'; CatalogNamespace = 'ns'; CatalogItemId = 'it'; InstallLocation = 'C:\epic jeu'; LaunchExecutable = 'jeu.exe'; AppCategories = @('public', 'games'); MainGameAppName = 'Tuile'; bIsIncompleteInstall = $false }
Item b @{ AppName = 'UE'; DisplayName = 'Moteur'; InstallLocation = 'C:\epic jeu'; LaunchExecutable = 'jeu.exe'; AppCategories = @('public', 'engines') }
Item c @{ AppName = 'DLC'; DisplayName = 'Extension'; InstallLocation = 'C:\epic jeu'; LaunchExecutable = 'jeu.exe'; AppCategories = @('public', 'games'); MainGameAppName = 'Tuile' }
# Une vraie appli du Store joue le jeu Xbox
$ax = @($i.apps | Where-Object { $_.id -match '^Microsoft\.[A-Za-z.]+_\w+!' })[0]; if ($ax) { New-Item 'C:\XboxGames\Jeu\Content' -ItemType Directory -Force | Out-Null; [IO.File]::WriteAllText('C:\XboxGames\Jeu\Content\MicrosoftGame.config', "<?xml version=`"1.0`"?><Game configVersion=`"1`"><Identity Name=`"$($ax.id.Split('_')[0])`" Publisher=`"CN=x`" Version=`"1.0.0.0`"/></Game>") }
foreach ($x in 'steam', 'com.epicgames.launcher') { $cr = "HKCU:\Software\Classes\$x"; New-Item "$cr\shell\open\command" -Force | Out-Null; Set-ItemProperty $cr 'URL Protocol' ''; Set-Item "$cr\shell\open\command" "powershell.exe -NoProfile -WindowStyle Hidden -Command `"Set-Content C:\lien-$x.txt '%1'`"" }
Start-Sleep 21; $w = [Diagnostics.Stopwatch]::StartNew(); $r = Appel GET '/jeux'; $j = $r.texte | ConvertFrom-Json
Verif 'jeux trouves, outils et extensions ecartes' ((@($j.jeux | Where-Object lanceur -ne 'xbox' | ForEach-Object id) -join ',') -eq 'steam:730,steam:620,epic:Tuile' -and @($j.jeux | Where-Object id -eq 'steam:620')[0].nom -ceq 'Jeu Été "2"') "$($w.ElapsedMilliseconds) ms $($r.texte)"
if ($ax) { Verif 'jeu Xbox trouve' (@($j.jeux | Where-Object lanceur -eq 'xbox').Count -eq 1) $ax.id }
$a = Appel GET '/image-jeu?id=steam:620'; $b = Appel GET '/image-jeu?id=epic:Tuile'; Verif 'affiche Steam et icone Epic' ($a.code -eq 200 -and $b.code -eq 200 -and $b.octets[1] -eq 0x50 -and $b.octets.Count -gt 1000) "$($a.octets.Count) $($b.octets.Count) $($b.texte.Length)"
$a = Appel POST '/jeu?id=steam:620'; $b = Appel POST '/jeu?id=epic:Tuile'; $jz = Appel POST '/jeu?id=steam:1'; for ($x = 0; $x -lt 20 -and -not ((Test-Path C:\lien-steam.txt) -and (Test-Path C:\lien-com.epicgames.launcher.txt)); $x++) { Start-Sleep 1 }
$l1 = "$(Get-Content C:\lien-steam.txt -ErrorAction SilentlyContinue)".TrimEnd('/'); $l2 = "$(Get-Content C:\lien-com.epicgames.launcher.txt -ErrorAction SilentlyContinue)"
Verif 'jeux lances par leur lanceur' ($l1 -eq 'steam://rungameid/620' -and $l2 -eq 'com.epicgames.launcher://apps/ns%3Ait%3ATuile?action=launch&silent=true' -and $jz.code -eq 400) "$l1 | $l2 | $($a.code) $($b.code) $($jz.code)"
# Epic installe autrement : absent du menu Demarrer, dossier de donnees deplace, ancien chemin qui n'existe plus
Remove-Item C:\lien-com.epicgames.launcher.txt -ErrorAction SilentlyContinue; $r = Appel POST '/action/jeu13'; for ($x = 0; $x -lt 15 -and -not (Test-Path C:\lien-com.epicgames.launcher.txt); $x++) { Start-Sleep 1 }
Verif 'Epic ouvert par son lien' ($r.code -eq 200 -and ((Test-Path C:\lien-com.epicgames.launcher.txt) -or @($i.apps | Where-Object nom -like '*Epic Games*').Count)) "$($r.code) $($r.texte) $(@($i.apps | Where-Object nom -like '*Epic*' | ForEach-Object nom) -join ', ')"
Remove-Item HKCU:\Software\Classes\com.epicgames.launcher -Recurse; $pe = "$env:ProgramFiles\Epic Games\Launcher\Portal\Binaries\Win64"; New-Item $pe, 'C:\Autre Epic' -ItemType Directory -Force | Out-Null; Copy-Item C:\Windows\System32\cmd.exe "$pe\EpicGamesLauncher.exe"
$r = Appel POST '/action/jeu13'; Start-Sleep 2; $pr = @(Get-Process EpicGamesLauncher -ErrorAction SilentlyContinue); Verif 'Epic ouvert par son programme' ($r.code -eq 200 -and $pr.Count -ge 1) "$($r.code) $($r.texte)"; 1..3 | ForEach-Object { Get-Process Epic*, UnrealCEFSubProcess -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2 }
Move-Item $ep 'C:\Autre Epic\Manifests'; New-Item 'HKLM:\SOFTWARE\WOW6432Node\Epic Games\EpicGamesLauncher', 'HKCU:\SOFTWARE\Epic Games\EOS' -Force | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Epic Games\EpicGamesLauncher' AppDataPath 'C:\disparu\Data\'; Set-ItemProperty 'HKCU:\SOFTWARE\Epic Games\EOS' ModSdkMetadataDir 'C:/Autre Epic/Manifests'
$dg = (Appel GET '/diagnostic').texte -split "`n" | Where-Object { $_ -like 'Lanceurs*' }; $r = (Appel GET '/jeux').texte | ConvertFrom-Json; Verif 'jeux Epic dans un dossier deplace' (@($r.jeux | Where-Object id -eq 'epic:Tuile').Count -eq 1) $dg
Remove-Item 'C:\Autre Epic\Manifests' -Recurse; $null = Appel GET '/diagnostic'; $r = (Appel GET '/jeux').texte | ConvertFrom-Json; Verif 'Epic present sans aucun jeu' ($r.presents.epic -eq $true -and @($r.jeux | Where-Object lanceur -eq 'epic').Count -eq 0) ''
New-Item "$env:ProgramData\Epic\UnrealEngineLauncher" -ItemType Directory -Force | Out-Null; [IO.File]::WriteAllText("$env:ProgramData\Epic\UnrealEngineLauncher\LauncherInstalled.dat", (ConvertTo-Json @{ InstallationList = @(@{ InstallLocation = 'C:\epic jeu'; NamespaceId = 'ns'; ItemId = 'it'; AppName = 'Tuile' }, @{ InstallLocation = 'C:\epic jeu'; AppName = 'UE_5.4' }) }), $u8)
$null = Appel GET '/diagnostic'; $r = (Appel GET '/jeux').texte | ConvertFrom-Json; Verif 'jeux Epic par la liste de secours' (@($r.jeux | Where-Object lanceur -eq 'epic' | ForEach-Object nom) -join ',' -eq 'epic jeu') (@($r.jeux | ForEach-Object nom) -join ', ')
if ($np) { $null = Appel POST "/fenetre?id=$($np.id)"; Start-Sleep 1 }
$f = @(((Appel GET '/fenetres').texte | ConvertFrom-Json).fenetres); $np = @($f | Where-Object { $_.processus -eq 'notepad' })[0]
Verif 'fenetres ouvertes' ($np -and $np.devant -and $np.nom) (($f | ForEach-Object { "$($_.nom) [$($_.processus)] titre=$($_.titre)" }) -join ' ; ')
Verif 'appli devant' (((Appel GET '/etat').texte | ConvertFrom-Json).devant -eq 'notepad') ((Appel GET '/etat').texte | ConvertFrom-Json).devant
$h = [IntPtr][long]$np.id; [void][T.R]::ShowWindow($h, 6); $aut = @($f | Where-Object { $_.processus -ne 'notepad' })[0]; $r = Appel POST "/fenetre?id=$($aut.id)"; Start-Sleep 1; Verif 'autre fenetre mise devant, bloc-notes reduit' ([T.R]::IsIconic($h) -and (Devant) -ne 'notepad') "$($r.code) $(Devant)"
$r = Appel POST "/fenetre?id=$($np.id)"; Start-Sleep 1; Verif 'fenetre reduite remise devant' ((Devant) -eq 'notepad' -and -not [T.R]::IsIconic($h)) "$($r.code) $(Devant)"
$r = Appel POST '/fenetre?id=1'; Verif 'fenetre fermee refusee' ($r.code -eq 500) $r.code
$r = Appel POST '/copier' "Été 😀`nligne 2"; $t = Get-Clipboard -Raw; Verif 'texte copie sur le PC' ($r.code -eq 200 -and $t -eq "Été 😀`r`nligne 2") "$($r.code) [$t]"
$c.pages[0] | Add-Member suit 'notepad' -Force; $r = Appel POST '/config' (ConvertTo-Json $c -Depth 8); Verif 'page liee a une appli' ($r.code -eq 200) $r.texte
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process
Start-Sleep 1; $null = (New-Object -ComObject WScript.Shell).SendKeys('^{ESC}'); Start-Sleep 3; $avant = Devant
$r = Appel POST '/action/e2'; $vu = ''; $suivi = @()
for ($x = 0; $x -lt 45; $x++) { $n = "$(Devant) / $((@(((Appel GET '/fenetres').texte | ConvertFrom-Json).fenetres) | ForEach-Object processus) -join ',')"; if ($n -ne $vu) { $vu = $n; $suivi += "$x $n" }; Start-Sleep -Milliseconds 200 }
"devant suivi : $($suivi -join ' | ')"; Verif 'appli devant meme avec le menu Demarrer ouvert' (@($suivi -match '^\d+ notepad /').Count -gt 0) "avant $avant, apres $(Devant)"
$t = Attendre-Bloc 'fin'; Verif 'texte ecrit avec le menu Demarrer ouvert' ($t -match 'Bonjour : suite') "[$t]"
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force
$r = Appel GET '/icone-app/e3'; Add-Type -AssemblyName System.Drawing
if ($r.code -eq 200) { $b = New-Object Drawing.Bitmap (New-Object IO.MemoryStream(, $r.octets)); $vu = 0; $vide = 0; for ($x = 0; $x -lt 96; $x += 4) { for ($y = 0; $y -lt 96; $y += 4) { if ($b.GetPixel($x, $y).A -eq 0) { $vide++ } else { $vu++ } } }; Verif 'icone d''appli' ($vu -gt 50 -and $vide -gt 20) "pleins $vu vides $vide"; "ICONE64 $([Convert]::ToBase64String($r.octets))" } else { Verif 'icone d''appli' $false "$($r.code) $($r.texte)" }

if ($env:COURT -eq 'oui') { Arreter; "== $script:rates essai(s) rate(s), partie courte"; exit $script:rates }
'== 3. Pare-feu'
"avant : $($i.parefeu)"
$r = Appel POST '/parefeu'; "demande : $($r.texte)"; for ($x = 0; $x -lt 60; $x++) { Start-Sleep 1; if (((Appel GET '/infos').texte | ConvertFrom-Json).parefeu -eq 'ouvert') { break } }; "apres $x s"
Get-NetFirewallRule -DisplayName 'Stream Deck iPad' -ErrorAction SilentlyContinue | ForEach-Object { "regle : $($_.Enabled) $($_.Action) $($_.Profile)" }
$i = (Appel GET '/infos').texte | ConvertFrom-Json; Verif 'autorisation reconnue' ($i.parefeu -eq 'ouvert') $i.parefeu


'== 4. Musique : page ouverte sans lecture, puis relance par le bouton'
$c = (Appel GET '/config').texte | ConvertFrom-Json; $c.pages[0].boutons[4] = Touche 'dz1' 'deezer' 'playlist:123'; $r = Appel POST '/config' (ConvertTo-Json $c -Depth 8); $r = Appel POST '/action/dz1'; "demande $($r.code) $($r.texte)"
$ok = $false; for ($n = 0; $n -lt 30; $n++) { Start-Sleep 1; $e = (Appel GET '/etat').texte | ConvertFrom-Json; if ($e.media -and $e.media.titre) { $ok = $true; break } }
Verif 'le titre demarre et s''affiche' ($ok -and $e.media.titre -eq 'Été indien' -and $e.media.artiste -eq 'Joe' -and $e.media.joue) "$n s : $($e.media | ConvertTo-Json -Compress)"
Get-Process msedge -ErrorAction SilentlyContinue | Where-Object MainWindowTitle | ForEach-Object { "fenetre : $($_.MainWindowTitle)" }
"relance : $(((Appel GET '/diagnostic').texte -split "`n") -match 'relance')"
Start-Sleep 3; $r = Appel GET '/pochette'; Verif 'pochette' ($r.code -eq 200 -and $r.octets.Length -gt 200) "$($r.code) $($r.octets.Length) octets"
$r = Appel POST '/position?s=40'; Start-Sleep 3; $e = (Appel GET '/etat').texte | ConvertFrom-Json; Verif 'avance dans le titre' ($e.media.position -ge 38 -and $e.media.position -lt 50) "position $($e.media.position) sur $($e.media.duree)"
$r = Appel POST '/media/lecture'; Start-Sleep 3; $e = (Appel GET '/etat').texte | ConvertFrom-Json; Verif 'pause' ($e.media.joue -eq $false) "joue $($e.media.joue)"
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
(Appel GET '/diagnostic').texte
$film = [regex]::Match([IO.File]::ReadAllText("$d\page.html"), "FILM = '([^']+)'").Groups[1].Value
[IO.File]::WriteAllText('C:\film.html', "<!DOCTYPE html><title>attente</title><video id=v playsinline src='$film'></video><script>v.play().catch(function(e){document.title='ERREUR '+e});v.ontimeupdate=function(){if(v.currentTime>1&&v.currentTime<50){v.currentTime=119}};v.onseeked=function(){document.title='FILM largeur '+v.videoWidth+' son '+v.webkitAudioDecodedByteCount+' duree '+Math.round(v.duration)}</script>")
Start-Process msedge -ArgumentList '--no-first-run --no-default-browser-check --autoplay-policy=no-user-gesture-required --user-data-dir=C:\edge2 --app=file:///C:/film.html'
for ($x = 0; $x -lt 20; $x++) { Start-Sleep 1; $t = @(Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match '^(FILM|ERREUR)' } | ForEach-Object MainWindowTitle)[0]; if ($t) { break } }
Verif 'film qui garde l''ecran allume' ($t -match '^FILM largeur 32 son [1-9]\d* duree 120') $t
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
$p = Get-Process -Id (Serveurs)[0].ProcessId; $c0 = $p.TotalProcessorTime.TotalSeconds; $w = [Diagnostics.Stopwatch]::StartNew()
$t = @(); while ($w.Elapsed.TotalSeconds -lt 15) { $x = [Diagnostics.Stopwatch]::StartNew(); $null = Appel GET '/etat'; $t += $x.ElapsedMilliseconds; Start-Sleep -Milliseconds 900 }
$p.Refresh(); $cpu = 100 * ($p.TotalProcessorTime.TotalSeconds - $c0) / $w.Elapsed.TotalSeconds / [Environment]::ProcessorCount
Verif 'leger' ($cpu -lt 8) ("processeur {0:n1} % de {1} coeurs, memoire {2:n0} Mo, reponse mediane {3} ms" -f $cpu, [Environment]::ProcessorCount, ($p.WorkingSet64 / 1MB), ($t | Sort-Object)[[int]($t.Count / 2)])
# Usage prolonge : autant de demandes que l'iPad en une heure, la memoire ne doit pas gonfler
function Memoire { $p.Refresh(); [int]($p.PrivateMemorySize64 / 1MB) }
$m = @(Memoire); $w.Restart()
foreach ($tour in 1..3) { for ($x = 0; $x -lt 1200; $x++) { $null = Appel GET '/etat'; if ($x % 6 -eq 0) { $null = Appel GET '/son'; $null = Appel GET '/fenetres' } }; $m += Memoire }
Verif 'memoire stable' ($m[3] - $m[1] -lt 40) "Mo : $($m -join ', ') en $([int]$w.Elapsed.TotalSeconds) s, poignees $($p.HandleCount)"
'== 5. Lancement cache, comme au demarrage de Windows'
Arreter; Verif 'arrete' ((Serveurs).Count -eq 0)
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Stream Deck iPad.lnk'; Verif 'raccourci cree' (Test-Path $lnk)
$avant = @(Get-Process | Where-Object MainWindowHandle -ne 0 | ForEach-Object Id)
Invoke-Item $lnk; $s = Attendre-Port; Verif 'demarre par le raccourci' ($s -ge 0) "$s s"; Start-Sleep 4
$neuf = @(Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $avant -notcontains $_.Id -and $_.MainWindowTitle -notlike '*wsl.exe' } | ForEach-Object { "$($_.ProcessName) [$($_.MainWindowTitle)]" }); Verif 'aucune fenetre' ($neuf.Count -eq 0) ($neuf -join ', ')
Serveurs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 7; $s = Attendre-Port 25; Verif 'relance seul apres un plantage' ($s -ge 0) "$s s"
$r = Appel POST '/demarrage?actif=0'; Verif 'lancement automatique coupe' (-not (Test-Path $lnk)) $r.texte
Arreter
'== 5 bis. Fichier des touches abime, demandes abimees'
function Relancer-Ici { Remove-Item "$d\arret" -Force -ErrorAction SilentlyContinue; Start-Process cmd.exe -ArgumentList '/c Lancer.cmd' -WorkingDirectory $d -WindowStyle Minimized; for ($x = 0; $x -lt 40; $x++) { Start-Sleep -Milliseconds 500; if ((Appel GET '/ping').texte -eq 'streamdeck') { return } } }
Relancer-Ici
$c = (Appel GET '/config').texte | ConvertFrom-Json; $c.pages[0].nom = 'Avant'; $null = Appel POST '/config' (ConvertTo-Json $c -Depth 8)
$c.pages[0].nom = 'Apres'; $c.pages[0].boutons[3] = Touche 'p1' 'page' 'Outils'; $c.pages[0].boutons[3].icone = 'emoji:🎮'; $r = Appel POST '/config' (ConvertTo-Json $c -Depth 8); Verif 'touche page et emoji' ($r.code -eq 200) $r.texte
Verif 'copie de secours' ((([IO.File]::ReadAllText("$d\touches-secours.json")) | ConvertFrom-Json).pages[0].nom -eq 'Avant')
function Brut([byte[]]$o) { try { $s = New-Object Net.Sockets.TcpClient '127.0.0.1', 8765; $s.ReceiveTimeout = 1500; $f = $s.GetStream(); $f.Write($o, 0, $o.Length); $b = New-Object byte[] 200; $n = $f.Read($b, 0, 200); $s.Close(); return [Text.Encoding]::ASCII.GetString($b, 0, $n).Split("`r")[0] } catch { return 'coupe' } }
$g = New-Object Random 7; $res = @()
$modeles = "GET /etat?k=$k HTTP/1.1`r`nHost: x`r`n`r`n", "POST /config?k=$k HTTP/1.1`r`nContent-Length: 5`r`n`r`n{`"a`":", "POST /son?k=$k&cible=pc&volume=999999999999 HTTP/1.1`r`n`r`n", "GET /icone-app/choix?k=$k&app=%FF%00%ZZ HTTP/1.1`r`n`r`n", "POST /position?k=$k&s=-1 HTTP/1.1`r`n`r`n", "GET /../serveur.ps1?k=$k HTTP/1.1`r`n`r`n"
foreach ($t in $modeles) { $res += Brut ([Text.Encoding]::ASCII.GetBytes($t)) }
for ($x = 0; $x -lt 120; $x++) { $o = [Text.Encoding]::ASCII.GetBytes($modeles[$x % 6]); for ($y = 0; $y -lt 6; $y++) { $o[$g.Next(4, $o.Length - 6)] = [byte]$g.Next(256) }; $res += Brut $o }
for ($x = 0; $x -lt 8; $x++) { $s = New-Object Net.Sockets.TcpClient '127.0.0.1', 8765 }
$w = [Diagnostics.Stopwatch]::StartNew(); $e = Appel GET '/etat'; Verif 'tient aux demandes abimees' ($e.code -eq 200 -and $w.ElapsedMilliseconds -lt 2000) "$($w.ElapsedMilliseconds) ms, reponses : $(($res | Group-Object | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ' ; ')"
Verif 'touches intactes' (((Appel GET '/config').texte | ConvertFrom-Json).pages[0].nom -eq 'Apres')
Arreter; [IO.File]::WriteAllBytes("$d\touches.json", (New-Object byte[] 900)); Relancer-Ici
$n = ((Appel GET '/config').texte | ConvertFrom-Json).pages[0].nom; Verif 'touches retrouvees apres un fichier abime' ($n -eq 'Avant') $n
Arreter; Remove-Item "$d\touches.json"; Relancer-Ici; $n = ((Appel GET '/config').texte | ConvertFrom-Json).pages[0].nom; Verif 'touches retrouvees apres un fichier efface' ($n -eq 'Avant') $n
Arreter
'== 6. Mise a jour depuis la version en ligne, puis version cassee'
git fetch -q --depth 1 origin main 2>&1 | Out-Null
$m = Join-Path $env:TEMP 'maj essai'; $depot = 'C:\depot'; New-Item $m, $depot -ItemType Directory -Force | Out-Null
$noms = 'serveur.ps1', 'page.html', 'icones.js', 'qr.js', 'icone.png', 'touches-depart.json', 'version.json', 'Lancer.cmd'
cmd /c "git archive --format=zip -o C:\ancien.zip FETCH_HEAD"; Expand-Archive C:\ancien.zip $m -Force
Copy-Item $noms $depot; $py = (Get-Command python).Source
function Rediriger($f) { $x = [IO.File]::ReadAllText($f); $x = $x -replace 'https://raw\.githubusercontent\.com/GHOUDANE-Sabri/streamdeck-ipad/main', 'http://127.0.0.1:9912'; $x = $x.Replace('$pause = 1800', '$pause = 3'); [IO.File]::WriteAllText($f, $x, (New-Object Text.UTF8Encoding $true)) }
Rediriger "$m\serveur.ps1"; Rediriger "$depot\serveur.ps1"
$c = [IO.File]::ReadAllText("$m\touches-depart.json") | ConvertFrom-Json; $c.pages[0].boutons[0].nom = 'Ma touche été'; [IO.File]::WriteAllText("$m\touches.json", (ConvertTo-Json $c -Depth 8))
& $py essais/../publier.py $depot 98
$web = Start-Process $py -ArgumentList '-m http.server 9912 --bind 127.0.0.1' -WorkingDirectory $depot -PassThru -WindowStyle Hidden
$ancien = ([IO.File]::ReadAllText("$m\version.json") | ConvertFrom-Json).version
Start-Process cmd.exe -ArgumentList '/c Lancer.cmd' -WorkingDirectory $m -WindowStyle Minimized
function Numero { try { ((Appel GET '/etat').texte | ConvertFrom-Json).numero } catch { 0 } }
$n = 0; for ($x = 0; $x -lt 40 -and $n -ne 98; $x++) { Start-Sleep 1; if (Test-Path "$m\cle.txt") { $k = [IO.File]::ReadAllText("$m\cle.txt").Trim(); $n = Numero } }
Verif "version $ancien vers la nouvelle" ($n -eq 98) "en $x s"
$c = (Appel GET '/config').texte | ConvertFrom-Json; Verif 'touches gardees et pages ajoutees' ($c.pages[0].boutons[0].nom -eq 'Ma touche été' -and $c.pages[-1].nom -eq 'Jeux' -and $c.pages[-1].boutons[0].valeur -eq 'minute' -and $c.maj -eq 6 -and @($c.pages | Where-Object nom -eq 'Outils').Count -eq 1) (($c.pages | ForEach-Object nom) -join ', ')
Verif 'lancement avec Windows active' (Test-Path $lnk)
$x = [IO.File]::ReadAllText("$depot\serveur.ps1"); [IO.File]::WriteAllText("$depot\serveur.ps1", $x.Replace("`$ErrorActionPreference = 'Stop'", "throw 'panne'"), (New-Object Text.UTF8Encoding $true)); & $py publier.py $depot 99
for ($x = 0; $x -lt 30 -and -not (Test-Path "$m\maj-refusee"); $x++) { Start-Sleep 1 }; Start-Sleep 8
Verif 'version cassee refusee, la precedente revient' ((Test-Path "$m\maj-refusee") -and (Numero) -eq 98) "version $(Numero)"
Stop-Process -Id $web.Id -Force; '--- journal de la mise a jour'; Get-Content "$m\journal.txt" -Encoding UTF8
Start-Sleep 2; '--- journal'; Get-Content (Join-Path $d 'journal.txt') -Encoding UTF8
Arreter
"== $script:rates essai(s) rate(s)"
exit $script:rates
