# Stream Deck iPad : petit serveur web local. Compatible Windows PowerShell 5.1.
# Avec la cle de l'adresse, l'iPad peut declencher les touches enregistrees, regler la lecture et lancer un contenu Deezer.
# Les touches se modifient uniquement depuis ce PC.
param([int]$Port = 8765, [switch]$SansEditeur)
$ErrorActionPreference = 'Stop'
if ($env:SDK_DEMARRAGE) { $SansEditeur = $true }
$ici = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8 = New-Object Text.UTF8Encoding $false

Add-Type -Namespace Sdk -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
[DllImport("user32.dll")] public static extern bool LockWorkStation();
'@

# ---------- Sorties audio (Windows Core Audio) ----------
$codeAudio = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace Sdk {
    [StructLayout(LayoutKind.Sequential)] public struct Cle { public Guid fmtid; public int pid; }
    [StructLayout(LayoutKind.Sequential)] public struct Variante { public ushort vt; public ushort r1; public ushort r2; public ushort r3; public IntPtr p; public IntPtr q; }
    [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        [PreserveSig] int GetCount(out uint n);
        [PreserveSig] int GetAt(uint i, out Cle c);
        [PreserveSig] int GetValue(ref Cle c, out Variante v);
    }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice {
        [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, out IntPtr o);
        [PreserveSig] int OpenPropertyStore(int acces, out IPropertyStore s);
        [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    }
    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection {
        [PreserveSig] int GetCount(out uint n);
        [PreserveSig] int Item(uint i, out IMMDevice d);
    }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator {
        [PreserveSig] int EnumAudioEndpoints(int flux, int etats, out IMMDeviceCollection c);
        [PreserveSig] int GetDefaultAudioEndpoint(int flux, int role, out IMMDevice d);
    }
    [ComImport, Guid("f8679f50-850a-41cf-9c72-430f290290c8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPolicyConfig {
        // Les dix premieres fonctions ne servent qu'a garder l'ordre, elles ne sont jamais appelees
        [PreserveSig] int F1(); [PreserveSig] int F2(); [PreserveSig] int F3(); [PreserveSig] int F4(); [PreserveSig] int F5();
        [PreserveSig] int F6(); [PreserveSig] int F7(); [PreserveSig] int F8(); [PreserveSig] int F9(); [PreserveSig] int F10();
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
    }
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Enumerateur { }
    [ComImport, Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9")] class Politique { }
    public class Sortie { public string Id; public string Nom; public bool Defaut; }
    public static class Audio {
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref Variante v);
        static void Ok(int hr) { if (hr < 0) Marshal.ThrowExceptionForHR(hr); }
        public static Sortie[] Lister() {
            IMMDeviceEnumerator e = (IMMDeviceEnumerator)new Enumerateur();
            string actuel = null; IMMDevice d;
            if (e.GetDefaultAudioEndpoint(0, 1, out d) >= 0 && d != null) Ok(d.GetId(out actuel));
            IMMDeviceCollection c; Ok(e.EnumAudioEndpoints(0, 1, out c));
            uint n; Ok(c.GetCount(out n));
            List<Sortie> l = new List<Sortie>();
            for (uint i = 0; i < n; i++) {
                Sortie s = new Sortie();
                Ok(c.Item(i, out d)); Ok(d.GetId(out s.Id));
                s.Nom = "Sortie " + (i + 1); s.Defaut = s.Id == actuel;
                IPropertyStore b;
                if (d.OpenPropertyStore(0, out b) >= 0) {
                    Cle k = new Cle(); k.fmtid = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"); k.pid = 14;
                    Variante v;
                    if (b.GetValue(ref k, out v) >= 0) {
                        if (v.vt == 31) s.Nom = Marshal.PtrToStringUni(v.p);
                        PropVariantClear(ref v);
                    }
                }
                l.Add(s);
            }
            return l.ToArray();
        }
        public static void Choisir(string id) {
            IPolicyConfig p = (IPolicyConfig)new Politique();
            for (int role = 0; role < 3; role++) Ok(p.SetDefaultEndpoint(id, role));
        }
    }
}
'@
try { Add-Type -TypeDefinition $codeAudio } catch { Write-Host "Le changement de sortie audio est indisponible : $($_.Exception.Message)" }

function Choisir-Sortie([string]$id) {
    # Sans identifiant : passe a la sortie suivante, puis revient a la premiere
    $l = @([Sdk.Audio]::Lister() | Sort-Object Id)
    if (-not $l.Count) { throw 'Aucune sortie audio active.' }
    if ($id) {
        $s = @($l | Where-Object { $_.Id -eq $id })[0]
        if (-not $s) { throw "Cette sortie audio n'est pas disponible." }
    } else {
        if ($l.Count -eq 1) { $script:retour = "Seule sortie active : $($l[0].Nom)"; return }
        $pos = -1
        for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i].Defaut) { $pos = $i } }
        $s = $l[($pos + 1) % $l.Count]
    }
    [Sdk.Audio]::Choisir($s.Id)
    $script:retour = "Son : $($s.Nom)"
}

# ---------- Clavier ----------
$vk = @{ ctrl = 0x11; alt = 0x12; shift = 0x10; win = 0x5B; enter = 0x0D; esc = 0x1B; space = 0x20; tab = 0x09; backspace = 0x08
    delete = 0x2E; up = 0x26; down = 0x28; left = 0x25; right = 0x27; home = 0x24; end = 0x23; pageup = 0x21; pagedown = 0x22 }
foreach ($n in 65..90) { $vk[([string][char]$n).ToLowerInvariant()] = $n }
foreach ($n in 0..9) { $vk["$n"] = 0x30 + $n }
foreach ($n in 1..12) { $vk["f$n"] = 0x6F + $n }
$etendues = 0x5B, 0x2E, 0x26, 0x28, 0x25, 0x27, 0x24, 0x23, 0x21, 0x22, 0xAD, 0xAE, 0xAF, 0xB0, 0xB1, 0xB3

function Test-Raccourci([string]$s) {
    $p = $s.Split('+')
    foreach ($m in @($p | Select-Object -SkipLast 1)) { if ('ctrl', 'alt', 'shift', 'win' -cnotcontains $m) { return $false } }
    $f = $p[$p.Length - 1]
    return ($vk.ContainsKey($f) -and ('ctrl', 'alt', 'shift', 'win' -cnotcontains $f))
}
function Presser([int[]]$codes) {
    $faits = @()
    try {
        foreach ($c in $codes) {
            $e = 0; if ($etendues -contains $c) { $e = 1 }
            [Sdk.Win]::keybd_event([byte]$c, 0, $e, [UIntPtr]::Zero); $faits = @($c) + $faits
        }
    } finally {
        foreach ($c in $faits) {
            $e = 2; if ($etendues -contains $c) { $e = 3 }
            [Sdk.Win]::keybd_event([byte]$c, 0, $e, [UIntPtr]::Zero)
        }
    }
}
function Raccourci([string]$s) { Presser @($s.Split('+') | ForEach-Object { $vk[$_] }) }

# ---------- Actions ----------
function Ouvrir-App([string]$id) { Start-Process 'explorer.exe' -ArgumentList "`"shell:AppsFolder\$id`"" }
function Trouver-App([string]$motif) { @($etat.apps | Where-Object { $_.nom -like $motif })[0] }
$commandes = @{
    'deezer'      = {
        $a = Trouver-App 'Deezer*'
        if ($a) { Ouvrir-App $a.id }
        elseif (Test-Path 'Registry::HKEY_CLASSES_ROOT\deezer') { Start-Process 'deezer://' }
        else { Start-Process 'https://www.deezer.com/' }
    }
    'vscode'      = {
        $a = Trouver-App 'Visual Studio Code*'
        if (-not $a) { throw 'VS Code est introuvable sur ce PC.' }
        Ouvrir-App $a.id
    }
    'lecture'     = { Presser 0xB3 }
    'precedent'   = { Presser 0xB1 }
    'suivant'     = { Presser 0xB0 }
    'muet'        = { Presser 0xAD }
    'son-moins'   = { Presser 0xAE }
    'son-plus'    = { Presser 0xAF }
    'audio-suivant' = { Choisir-Sortie '' }
    'explorateur' = { Start-Process 'explorer.exe' }
    'bureau'      = { Raccourci 'win+d' }
    'capture'     = { Raccourci 'win+shift+s' }
    'taches'      = { Raccourci 'ctrl+shift+esc' }
    'verrouiller' = { if (-not [Sdk.Win]::LockWorkStation()) { throw 'Windows a refuse le verrouillage.' } }
}
function Executer($b) {
    switch -CaseSensitive ($b.type) {
        'commande'  { & $commandes[$b.valeur] }
        'app'       { Ouvrir-App $b.valeur }
        'site'      { Start-Process $b.valeur }
        'raccourci' { Raccourci $b.valeur }
        'audio'     { Choisir-Sortie $b.valeur }
    }
}

# ---------- Deezer ----------
Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$apiDeezer = 'https://api.deezer.com'
$web = New-Object Net.Http.HttpClient
$web.Timeout = [TimeSpan]::FromSeconds(8)
$web.MaxResponseContentBufferSize = 4MB

function Lancer-Deezer([string]$type, [string]$id) {
    $chemin = "www.deezer.com/$type/${id}?autoplay=true"
    if ((Trouver-App 'Deezer*') -or (Test-Path 'Registry::HKEY_CLASSES_ROOT\deezer')) {
        try { Start-Process "deezer://$chemin"; return } catch { }
    }
    Start-Process "https://$chemin"
}
function Lire-Param([string]$params, [string]$nom) {
    if ($params -cmatch "[?&]$nom=([^&]*)") { return [Uri]::UnescapeDataString($Matches[1]) }
    return ''
}

# ---------- Touches enregistrees ----------
$fichier = Join-Path $ici 'touches.json'
$script:config = $null; $script:configTexte = ''; $script:version = ''

function Verifier-Config([string]$texte) {
    $c = $texte | ConvertFrom-Json
    $pages = @($c.pages)
    if ($pages.Count -lt 1 -or $pages.Count -gt 8) { throw 'Nombre de pages invalide.' }
    foreach ($p in $pages) {
        if ($p.nom -isnot [string] -or $p.nom.Length -gt 20) { throw 'Nom de page invalide.' }
        if (@($p.boutons).Count -ne 15) { throw 'Page invalide.' }
        foreach ($b in $p.boutons) {
            if ($null -eq $b) { continue }
            foreach ($k in 'id', 'nom', 'icone', 'couleur', 'type', 'valeur') { if ($b.$k -isnot [string]) { throw 'Touche invalide.' } }
            if ($b.id -cnotmatch '^[a-z0-9]{2,20}\z' -or $b.nom.Length -gt 40 -or $b.valeur.Length -gt 1000) { throw 'Touche invalide.' }
            if ($b.couleur -cnotmatch '^#[0-9a-f]{6}\z') { throw 'Couleur invalide.' }
            $ok = switch -CaseSensitive ($b.type) {
                'commande'  { $commandes.ContainsKey($b.valeur) }
                'app'       { $b.valeur -notmatch '["\r\n]' }
                'site'      { $u = $null; [Uri]::TryCreate($b.valeur, [UriKind]::Absolute, [ref]$u) -and ('http', 'https' -contains $u.Scheme) }
                'raccourci' { Test-Raccourci $b.valeur }
                'audio'     { $b.valeur -match '^\{0\.0\.0\.\d+\}\.\{[0-9a-f-]{36}\}\z' }
                default     { $false }
            }
            if (-not $ok) { throw "L'action de la touche $($b.nom) est invalide." }
        }
    }
    if ($null -ne $c.deezer) {
        if ($c.deezer.profil -isnot [string] -or $c.deezer.profil -notmatch '^\d{0,20}\z') { throw 'Profil Deezer invalide.' }
        $f = @($c.deezer.favoris | Where-Object { $_ })
        if ($f.Count -gt 50) { throw 'Trop de playlists ajoutees.' }
        foreach ($x in $f) {
            if ($x.type -cnotmatch '^(playlist|album)\z' -or [string]$x.id -notmatch '^\d{1,20}\z' -or $x.nom -isnot [string] -or $x.nom.Length -gt 60) { throw 'Playlist invalide.' }
        }
    }
    return $c
}
function Adopter([string]$texte) {
    $script:config = Verifier-Config $texte
    $script:configTexte = $texte
    $script:version = [Guid]::NewGuid().ToString('N')
}
if (-not (Test-Path $fichier)) { Copy-Item (Join-Path $ici 'touches-depart.json') $fichier }
try { Adopter ([IO.File]::ReadAllText($fichier, $utf8)) }
catch {
    Write-Host "touches.json est illisible ($($_.Exception.Message)). Il est garde sous touches-abime.json et les touches de depart sont remises."
    Move-Item $fichier (Join-Path $ici 'touches-abime.json') -Force
    Copy-Item (Join-Path $ici 'touches-depart.json') $fichier
    Adopter ([IO.File]::ReadAllText($fichier, $utf8))
}

# Nouveaute : ajoute une seule fois la touche de sortie audio, sur la premiere case libre
if (-not $script:config.maj) {
    $avant = $script:configTexte
    try {
        $c = $avant | ConvertFrom-Json
        $place = $false
        foreach ($p in $c.pages) {
            for ($i = 0; $i -lt 15 -and -not $place; $i++) {
                if ($null -eq $p.boutons[$i]) {
                    $p.boutons[$i] = [pscustomobject]@{ id = 'audio1'; nom = 'Sortie audio'; icone = 'headphones'; couleur = '#f0a860'; type = 'commande'; valeur = 'audio-suivant' }
                    $place = $true
                }
            }
        }
        $c | Add-Member -NotePropertyName maj -NotePropertyValue 2 -Force
        $t = ConvertTo-Json -InputObject $c -Depth 8
        Adopter $t
        Copy-Item $fichier (Join-Path $ici 'touches-avant-maj.json') -Force
        [IO.File]::WriteAllText($fichier, $t, $utf8)
    } catch { Write-Host "La touche audio n'a pas pu etre ajoutee : $($_.Exception.Message)"; Adopter $avant }
}

# ---------- Cle secrete, creee au premier lancement ----------
$fichierCle = Join-Path $ici 'cle.txt'
if (Test-Path $fichierCle) { $cle = ([IO.File]::ReadAllText($fichierCle)).Trim() } else { $cle = '' }
if ($cle -cnotmatch '^[a-z0-9]{8,}\z') {
    $lettres = 'abcdefghjkmnpqrstuvwxyz23456789'
    $o = New-Object byte[] 14
    ([Security.Cryptography.RandomNumberGenerator]::Create()).GetBytes($o)
    $cle = -join ($o | ForEach-Object { $lettres[$_ % $lettres.Length] })
    [IO.File]::WriteAllText($fichierCle, $cle)
}

# ---------- Mesures et liste des applis, en arriere-plan ----------
$app = [string](Get-Item (Join-Path $ici 'page.html')).LastWriteTimeUtc.Ticks
$etat = [hashtable]::Synchronized(@{ cpu = $null; ram = $null; gpu = $null; disque = $null; apps = @(); pret = $false; media = $null; pochette = $null; pochetteType = ''; ips = @() })
$fond = [PowerShell]::Create()
[void]$fond.AddScript({
    param($etat)
    $tour = 0
    try { $etat.apps = @(Get-StartApps -ErrorAction Stop | Sort-Object Name | ForEach-Object { @{ nom = [string]$_.Name; id = [string]$_.AppID } }) } catch { }
    $etat.pret = $true
    while ($true) {
        # Adresses et applis changent apres le demarrage du PC : on les relit de temps en temps
        if ($tour % 10 -eq 0) {
            try { $etat.ips = @(Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway } | ForEach-Object { $_.IPv4Address } | ForEach-Object { [string]$_.IPAddress }) } catch { }
        }
        $tour++
        if ($tour % 60 -eq 0) {
            try {
                $neuves = @(Get-StartApps -ErrorAction Stop | Sort-Object Name | ForEach-Object { @{ nom = [string]$_.Name; id = [string]$_.AppID } })
                if ($neuves.Count) { $etat.apps = $neuves }
            } catch { }
        }
        try { $etat.cpu = [int](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime }
        catch { $etat.cpu = $null }
        try {
            $m = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
            $etat.ram = [int](100 - 100 * $m.FreePhysicalMemory / $m.TotalVisibleMemorySize)
        } catch { $etat.ram = $null }
        try {
            $g = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop |
                Where-Object { $_.Name -like '*engtype_3D' } | Measure-Object UtilizationPercentage -Sum
            if ($g.Count) { $etat.gpu = [int][Math]::Min(100, $g.Sum) } else { $etat.gpu = $null }
        } catch { $etat.gpu = $null }
        try { $etat.disque = [int][Math]::Floor((New-Object IO.DriveInfo 'C').AvailableFreeSpace / 1GB) } catch { $etat.disque = $null }
        Start-Sleep -Milliseconds 2000
    }
}).AddArgument($etat)
[void]$fond.BeginInvoke()

# ---------- Lancement a l'ouverture de la session Windows ----------
$fichierDemarrage = Join-Path $ici 'Demarrage.cmd'
$dossierDemarrage = [Environment]::GetFolderPath('Startup')
$raccourci = ''
if ($dossierDemarrage) { $raccourci = Join-Path $dossierDemarrage 'Stream Deck iPad.lnk' }
function Test-Demarrage { return [bool]($raccourci -and (Test-Path $raccourci)) }
function Ecrire-Raccourci {
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut($raccourci)
    $l.TargetPath = $fichierDemarrage; $l.WorkingDirectory = $ici; $l.WindowStyle = 7
    $l.Description = 'Stream Deck iPad'
    $l.Save()
}
function Regler-Demarrage([bool]$actif) {
    if (-not $raccourci) { throw 'Le dossier Demarrage de Windows est introuvable.' }
    if ($actif) {
        [IO.File]::WriteAllText($fichierDemarrage, "@echo off`r`nset SDK_DEMARRAGE=1`r`ncall `"%~dp0Lancer.cmd`"`r`n", [Text.Encoding]::ASCII)
        Ecrire-Raccourci
    } elseif (Test-Path $raccourci) { Remove-Item $raccourci -Force }
}

# ---------- Mises a jour, telechargees depuis le depot GitHub du projet ----------
$source = 'https://raw.githubusercontent.com/GHOUDANE-Sabri/streamdeck-ipad/main'
$fichiersMaj = 'serveur.ps1', 'page.html', 'icones.js', 'qr.js', 'icone.png', 'touches-depart.json'
$fichierVersion = Join-Path $ici 'version.json'
$numero = 0
try { $numero = [int]([IO.File]::ReadAllText($fichierVersion) | ConvertFrom-Json).version } catch { }
$dossierNeuf = Join-Path $ici 'maj-prete'; $dossierAvant = Join-Path $ici 'maj-avant'; $temoin = Join-Path $ici 'maj-en-cours'; $refusee = Join-Path $ici 'maj-refusee'
$maj = [hashtable]::Synchronized(@{ prete = 0; erreur = '' })
$script:relancer = $false

$chercheur = [PowerShell]::Create()
[void]$chercheur.AddScript({
    param($maj, $source, $noms, $numero, $dossier, $refusee)
    Add-Type -AssemblyName System.Net.Http
    $w = New-Object Net.Http.HttpClient; $w.Timeout = [TimeSpan]::FromSeconds(30); $w.MaxResponseContentBufferSize = 5MB
    $sha = [Security.Cryptography.SHA256]::Create()
    $essais = 0
    while ($true) {
        $pause = 1800
        try {
            $brut = $w.GetByteArrayAsync("$source/version.json?t=$([DateTime]::UtcNow.Ticks)").Result
            $v = [Text.Encoding]::UTF8.GetString($brut) | ConvertFrom-Json
            $n = [int]$v.version; $non = 0
            if (Test-Path $refusee) { try { $non = [int][IO.File]::ReadAllText($refusee) } catch { } }
            if ($n -gt $numero -and $n -ne $maj.prete -and $n -ne $non) {
                $contenus = @{}
                foreach ($nom in $noms) {
                    $o = $w.GetByteArrayAsync("$source/${nom}?v=$n").Result
                    $h = [BitConverter]::ToString($sha.ComputeHash($o)).Replace('-', '')
                    if ($h -ne [string]$v.fichiers.$nom) { throw "Fichier $nom incomplet." }
                    $contenus[$nom] = $o
                }
                # Tout est recu et verifie : on prepare le dossier en une fois
                $maj.prete = 0
                if (Test-Path $dossier) { Remove-Item $dossier -Recurse -Force }
                [void](New-Item $dossier -ItemType Directory)
                foreach ($nom in $noms) { [IO.File]::WriteAllBytes((Join-Path $dossier $nom), $contenus[$nom]) }
                [IO.File]::WriteAllBytes((Join-Path $dossier 'version.json'), $brut)
                $maj.prete = $n
            }
            $maj.erreur = ''
            $essais = 100
        } catch {
            $maj.erreur = $_.Exception.Message
            # Au demarrage du PC, le Wi-Fi arrive parfois apres nous
            $essais++
            if ($essais -lt 10) { $pause = 15 }
        }
        Start-Sleep -Seconds $pause
    }
}).AddArgument($maj).AddArgument($source).AddArgument($fichiersMaj).AddArgument($numero).AddArgument($dossierNeuf).AddArgument($refusee)

function Installer-Maj {
    # Garde la version actuelle : Lancer.cmd la remet si la nouvelle ne demarre pas
    if (-not $maj.prete) { throw 'Aucune mise a jour prete.' }
    if (Test-Path $dossierAvant) { Remove-Item $dossierAvant -Recurse -Force }
    [void](New-Item $dossierAvant -ItemType Directory)
    foreach ($nom in @($fichiersMaj) + 'version.json') {
        $f = Join-Path $ici $nom
        if (Test-Path $f) { Copy-Item $f $dossierAvant }
    }
    [IO.File]::WriteAllText($temoin, [string]$maj.prete)
    foreach ($nom in @($fichiersMaj) + 'version.json') { Copy-Item (Join-Path $dossierNeuf $nom) (Join-Path $ici $nom) -Force }
    Remove-Item $dossierNeuf -Recurse -Force
    $maj.prete = 0
    $script:relancer = $true
}

# ---------- Morceau en cours, donne par Windows, quelle que soit l'appli ----------
$ecouteMedia = [PowerShell]::Create()
[void]$ecouteMedia.AddScript({
    param($etat)
    #MEDIA
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
        $null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
        $enTache = @([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
        $enFlux = @([System.IO.WindowsRuntimeStreamExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsStreamForRead' -and $_.GetParameters().Count -eq 1 })[0]
    } catch { return }
    function Attendre($operation, [type]$type) {
        $t = $enTache.MakeGenericMethod($type).Invoke($null, @($operation))
        if (-not $t.Wait(3000)) { throw 'Delai depasse.' }
        $t.Result
    }
    $gestion = $null; $cleTitre = ''; $essais = 0; $md5 = [Security.Cryptography.MD5]::Create(); $image = ''
    while ($true) {
        try {
            if (-not $gestion) {
                $gestion = Attendre ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
            }
            # Priorite : Deezer qui joue, puis ce qui joue, puis la derniere appli utilisee
            $choix = $gestion.GetCurrentSession(); $note = -1
            foreach ($x in @($gestion.GetSessions())) {
                $n = 0
                if ([string]$x.GetPlaybackInfo().PlaybackStatus -eq 'Playing') { $n = 2 }
                if ($x.SourceAppUserModelId -like '*deezer*') { $n++ }
                if ($n -gt $note -and $n -gt 0) { $note = $n; $choix = $x }
            }
            if (-not $choix) { $etat.media = $null; $etat.pochette = $null; $cleTitre = '' }
            else {
                $m = Attendre ($choix.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
                $joue = [string]$choix.GetPlaybackInfo().PlaybackStatus -eq 'Playing'
                $titre = [string]$m.Title; $artiste = [string]$m.Artist
                $k = "$titre|$artiste|$($choix.SourceAppUserModelId)"
                if ($k -cne $cleTitre) { $cleTitre = $k; $essais = 0; $image = ''; $etat.pochette = $null }
                # La pochette arrive parfois apres le titre : on la relit quelques fois
                if ($essais -lt 4) {
                    $essais++
                    if ($m.Thumbnail) {
                        try {
                            $flux = Attendre ($m.Thumbnail.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
                            $lu = $enFlux.Invoke($null, @($flux)); $mem = New-Object IO.MemoryStream
                            try { $lu.CopyTo($mem) } finally { $lu.Dispose() }
                            $octets = $mem.ToArray()
                            if ($octets.Length -gt 0 -and $octets.Length -lt 5MB) {
                                $genre = 'image/jpeg'; if ($octets[0] -eq 0x89) { $genre = 'image/png' }
                                $etat.pochetteType = $genre; $etat.pochette = $octets
                                $image = [BitConverter]::ToString($md5.ComputeHash($octets)).Replace('-', '')
                            }
                        } catch { }
                    }
                }
                $pos = 0; $dur = 0
                try {
                    $t = $choix.GetTimelineProperties()
                    $dur = $t.EndTime.TotalSeconds; $pos = $t.Position.TotalSeconds
                    if ($joue -and $dur -gt 0) { $pos += ([DateTimeOffset]::Now - $t.LastUpdatedTime).TotalSeconds }
                    $pos = [Math]::Max(0, [Math]::Min($pos, $dur))
                } catch { }
                $etat.media = @{ titre = $titre; artiste = $artiste; joue = $joue; position = [int]$pos; duree = [int]$dur; image = $image }
            }
        } catch { $gestion = $null; $etat.media = $null }
        Start-Sleep -Milliseconds 800
    }
    #FIN-MEDIA
}).AddArgument($etat)
[void]$ecouteMedia.BeginInvoke()

# ---------- Serveur ----------
function Envoyer($client, [string]$statut, [string]$type, [byte[]]$b) {
    $t = "HTTP/1.1 $statut`r`nContent-Type: $type`r`nContent-Length: $($b.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nX-Frame-Options: DENY`r`nReferrer-Policy: no-referrer`r`nConnection: close`r`n`r`n"
    $h = [Text.Encoding]::ASCII.GetBytes($t)
    $flux = $client.GetStream()
    $flux.Write($h, 0, $h.Length); $flux.Write($b, 0, $b.Length); $flux.Flush()
}
function Repondre($client, [string]$statut, [string]$type, [string]$corps) { Envoyer $client $statut "$type; charset=utf-8" $utf8.GetBytes($corps) }
function Repondre-Fichier($client, [string]$type, [string]$nom) { Envoyer $client '200 OK' $type ([IO.File]::ReadAllBytes((Join-Path $ici $nom))) }

function Traiter($client, [string]$premiere, [string]$corps) {
    if ($premiere -cnotmatch '^(GET|POST) (/[^ ?]*)(\?[^ ]*)? HTTP/1\.[01]\z') { Repondre $client '400 Bad Request' 'text/plain' 'Requete invalide'; return }
    $route = $Matches[1] + ' ' + $Matches[2]; $params = [string]$Matches[3]
    # Fichiers sans secret
    switch -CaseSensitive ($route) {
        'GET /icones.js' { Repondre-Fichier $client 'text/javascript; charset=utf-8' 'icones.js'; return }
        'GET /qr.js'     { Repondre-Fichier $client 'text/javascript; charset=utf-8' 'qr.js'; return }
        'GET /icone.png' { Repondre-Fichier $client 'image/png' 'icone.png'; return }
    }
    if ($params -cnotmatch '[?&]k=([a-z0-9]+)(&|\z)' -or $Matches[1] -cne $cle) {
        Repondre $client '403 Forbidden' 'text/plain' 'Adresse incomplete ou ancienne : scanne le code affiche sur le PC.'; return
    }
    if ('GET /editer', 'GET /infos', 'POST /config', 'GET /deezer/lien', 'POST /demarrage' -ccontains $route) {
        if (-not [Net.IPAddress]::IsLoopback($client.Client.RemoteEndPoint.Address)) {
            Repondre $client '403 Forbidden' 'text/plain' 'Les touches se modifient seulement depuis le PC.'; return
        }
    }
    switch -CaseSensitive ($route) {
        'GET /'       { Repondre-Fichier $client 'text/html; charset=utf-8' 'page.html'; return }
        'GET /editer' { Repondre-Fichier $client 'text/html; charset=utf-8' 'page.html'; return }
        'GET /config' { Repondre $client '200 OK' 'application/json' $script:configTexte; return }
        'GET /etat'   {
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -InputObject @{ cpu = $etat.cpu; ram = $etat.ram; gpu = $etat.gpu; disque = $etat.disque; version = $script:version; app = $app; media = $etat.media; numero = $numero; maj = $maj.prete }); return
        }
        'GET /infos'  {
            $sorties = @()
            try { $sorties = @([Sdk.Audio]::Lister() | ForEach-Object { @{ id = $_.Id; nom = $_.Nom } }) } catch { }
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -Depth 4 -InputObject @{ apps = @($etat.apps); adresses = @($etat.ips | Where-Object { $_ } | ForEach-Object { "http://${_}:$Port/?k=$cle" }); demarrage = (Test-Demarrage); sorties = @($sorties); pret = $etat.pret }); return
        }
        'POST /demarrage' {
            try { Regler-Demarrage ((Lire-Param $params 'actif') -eq '1'); Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' "Reglage impossible : $($_.Exception.Message)" }
            return
        }
        'POST /maj' {
            try { Installer-Maj; Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' "Mise a jour impossible : $($_.Exception.Message)" }
            return
        }
        'GET /pochette' {
            $img = $etat.pochette
            if ($img) { Envoyer $client '200 OK' $etat.pochetteType $img } else { Repondre $client '404 Not Found' 'text/plain' 'Pas de pochette' }
            return
        }
        'GET /deezer/recherche' {
            $q = Lire-Param $params 'q'; $genre = Lire-Param $params 'genre'
            if (-not $q.Trim() -or $q.Length -gt 200 -or $genre -cnotmatch '^(track|album|playlist)\z') { Repondre $client '400 Bad Request' 'text/plain' 'Recherche invalide.'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/search/${genre}?limit=40&q=$([Uri]::EscapeDataString($q))"); return
        }
        'GET /deezer/playlists' {
            $profil = [string]$script:config.deezer.profil
            if (-not $profil) { Repondre $client '200 OK' 'application/json' '{"data":[]}'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/user/$profil/playlists?limit=100"); return
        }
        'GET /deezer/contenu' {
            $genre = Lire-Param $params 'genre'; $id = Lire-Param $params 'id'
            if ($genre -cnotmatch '^(album|playlist)\z' -or $id -cnotmatch '^[0-9]{1,20}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Contenu invalide.'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/$genre/$id/tracks?limit=200"); return
        }
        'POST /deezer/jouer' {
            $genre = Lire-Param $params 'genre'; $id = Lire-Param $params 'id'
            if ($genre -cnotmatch '^(track|album|playlist)\z' -or $id -cnotmatch '^[0-9]{1,20}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Contenu invalide.'; return }
            try { Lancer-Deezer $genre $id } catch { Repondre $client '500 Internal Server Error' 'text/plain' "Deezer n'a pas pu s'ouvrir."; return }
            Repondre $client '200 OK' 'text/plain' 'ok'; return
        }
        'GET /deezer/lien' {
            # Lien court de partage : on suit la redirection pour trouver le vrai numero
            $u = $null
            if (-not [Uri]::TryCreate((Lire-Param $params 'u'), [UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https' -or ('link.deezer.com', 'deezer.page.link' -notcontains $u.Host)) {
                Repondre $client '400 Bad Request' 'text/plain' 'Lien Deezer invalide.'; return
            }
            $script:differe = $web.GetAsync($u, [Net.Http.HttpCompletionOption]::ResponseHeadersRead); return
        }
        'POST /config' {
            try {
                [void](Verifier-Config $corps)
                $tmp = "$fichier.tmp"
                [IO.File]::WriteAllText($tmp, $corps, $utf8)
                Move-Item $tmp $fichier -Force
                Adopter $corps
                Repondre $client '200 OK' 'text/plain' $script:version
            } catch { Repondre $client '400 Bad Request' 'text/plain' "Non enregistre : $($_.Exception.Message)" }
            return
        }
    }
    if ($route -cmatch '^POST /media/(lecture|precedent|suivant|son-moins|son-plus|muet)\z') {
        try { & $commandes[$Matches[1]] | Out-Null } catch { Repondre $client '500 Internal Server Error' 'text/plain' $_.Exception.Message; return }
        Repondre $client '200 OK' 'text/plain' 'ok'; return
    }
    if ($route -cmatch '^POST /action/([a-z0-9]+)\z') {
        $id = $Matches[1]
        $b = @($script:config.pages | ForEach-Object { $_.boutons } | Where-Object { $_ -and $_.id -ceq $id })[0]
        if ($b) {
            $script:retour = 'ok'
            try { Executer $b | Out-Null }
            catch { Write-Host "$($b.nom) : $($_.Exception.Message)"; Repondre $client '500 Internal Server Error' 'text/plain' $_.Exception.Message; return }
            Repondre $client '200 OK' 'text/plain' $script:retour; return
        }
    }
    Repondre $client '404 Not Found' 'text/plain' 'Introuvable'
}

$ecoute = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Any), $Port
$editeur = "http://127.0.0.1:$Port/editer?k=$cle"
try { $ecoute.Start() } catch {
    Write-Host "  Le Stream Deck tourne deja dans une autre fenetre (port $Port)."
    if (-not $SansEditeur -and -not (Test-Path $temoin)) { Write-Host '  Sa page de reglage va s''ouvrir.'; try { Start-Process $editeur } catch { } }
    exit 1
}

# Le serveur ecoute : une mise a jour qui arrive ici a bien demarre
if (Test-Path $temoin) { Remove-Item $temoin -Force; Write-Host "  Mise a jour installee : version $numero." }
[void]$chercheur.BeginInvoke()
# Active une seule fois ; ensuite, la case de la page de reglage decide
$dejaRegle = Join-Path $ici 'demarrage-regle'
try {
    if (-not (Test-Path $dejaRegle)) { Regler-Demarrage $true; [IO.File]::WriteAllText($dejaRegle, '1'); Write-Host '  Le Stream Deck se lancera avec Windows.' }
    elseif (Test-Demarrage) { Regler-Demarrage $true }
} catch { Write-Host "  Lancement automatique non regle : $($_.Exception.Message)" }
$arrivee = [DateTime]::UtcNow

Write-Host ''
Write-Host '  Le Stream Deck tourne. Pour le regler ou connecter l''iPad, ouvre sur ce PC :'
Write-Host "     $editeur" -ForegroundColor Green
Write-Host ''
Write-Host '  Laisse cette fenetre ouverte (tu peux la reduire). La fermer arrete tout.'
if (-not $SansEditeur) { try { Start-Process $editeur } catch { } }

# Safari ouvre parfois des connexions vides : on ne lit que celles qui ont parle.
$attente = New-Object Collections.ArrayList
$tampon = New-Object byte[] 65536
$taches = New-Object Collections.ArrayList
$script:differe = $null
try {
    while (-not $script:relancer) {
        # Une mise a jour trouvee juste apres le lancement s'installe seule. Plus tard, un bouton le propose.
        if ($maj.prete -and ([DateTime]::UtcNow - $arrivee).TotalSeconds -lt 180) { try { Installer-Maj } catch { $maj.prete = 0; Write-Host "  Mise a jour impossible : $($_.Exception.Message)" } }
        while ($ecoute.Pending()) {
            $c = $ecoute.AcceptTcpClient(); $c.SendTimeout = 2000; $c.NoDelay = $true
            if ($attente.Count -ge 50) { $c.Close(); continue }
            [void]$attente.Add(@{ client = $c; debut = [DateTime]::UtcNow; octets = (New-Object IO.MemoryStream) })
        }
        foreach ($a in @($attente)) {
            $fini = $false
            try {
                if ($a.client.Available -gt 0) {
                    $n = $a.client.GetStream().Read($tampon, 0, $tampon.Length)
                    $a.octets.Write($tampon, 0, $n)
                    $tout = $a.octets.ToArray()
                    $tete = [Text.Encoding]::ASCII.GetString($tout)
                    $fin = $tete.IndexOf("`r`n`r`n", [StringComparison]::Ordinal)
                    if ($fin -ge 0) {
                        $tete = $tete.Substring(0, $fin); $long = 0
                        if ($tete -match '(?im)^Content-Length: *(\d{1,6})\r?$') { $long = [int]$Matches[1] }
                        if ($tout.Length -ge $fin + 4 + $long) {
                            $fini = $true
                            Traiter $a.client ($tete -split "`r`n")[0] $utf8.GetString($tout, $fin + 4, $long)
                        }
                    }
                    if ($tout.Length -gt 400000) { $fini = $true }
                }
                if (([DateTime]::UtcNow - $a.debut).TotalSeconds -gt 10) { $fini = $true }
            } catch { $fini = $true }
            if ($fini) {
                $attente.Remove($a)
                if ($script:differe) { [void]$taches.Add(@{ client = $a.client; tache = $script:differe }); $script:differe = $null }
                else { $a.client.Close() }
            }
        }
        # Reponses de Deezer, attendues sans bloquer les touches
        foreach ($d in @($taches)) {
            if (-not $d.tache.IsCompleted) { continue }
            $taches.Remove($d)
            try {
                if ($d.tache.IsFaulted -or $d.tache.IsCanceled) { Repondre $d.client '502 Bad Gateway' 'text/plain' 'Deezer ne repond pas.' }
                elseif ($d.tache.Result -is [Net.Http.HttpResponseMessage]) {
                    $rep = $d.tache.Result; $adresse = [string]$rep.RequestMessage.RequestUri; $rep.Dispose()
                    Repondre $d.client '200 OK' 'text/plain' $adresse
                } else { Envoyer $d.client '200 OK' 'application/json; charset=utf-8' $d.tache.Result }
            } catch { }
            $d.client.Close()
        }
        Start-Sleep -Milliseconds 10
    }
} finally { $ecoute.Stop(); [void]$chercheur.BeginStop($null, $null); [void]$fond.BeginStop($null, $null); [void]$ecouteMedia.BeginStop($null, $null) }
if ($script:relancer) { [Environment]::Exit(42) }
