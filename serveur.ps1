# Stream Deck iPad : petit serveur web local. Compatible Windows PowerShell 5.1.
# Avec la cle de l'adresse, l'iPad peut declencher les touches enregistrees, regler la lecture et lancer un contenu Deezer.
# Les touches se modifient uniquement depuis ce PC.
param([int]$Port = 8765, [switch]$SansEditeur)
$ErrorActionPreference = 'Stop'
if ($env:SDK_DEMARRAGE) { $SansEditeur = $true }
$ici = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8 = New-Object Text.UTF8Encoding $false
$fichierJournal = Join-Path $ici 'journal.txt'
$cache = [bool]$env:SDK_CACHE

function Noter([string]$texte) {
    # Trace courte des incidents, pour pouvoir depanner a distance. Jamais la cle.
    Write-Host "  $texte"
    try {
        if ((Test-Path $fichierJournal) -and (Get-Item $fichierJournal).Length -gt 200KB) { Move-Item $fichierJournal "$fichierJournal.ancien" -Force }
        [IO.File]::AppendAllText($fichierJournal, "$([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')) $texte`r`n", $utf8)
    } catch { }
}
# Windows marque les fichiers telecharges et redemande a chaque lancement : on leve la marque sur ce dossier
try { Get-ChildItem -LiteralPath $ici -File | Unblock-File -ErrorAction SilentlyContinue } catch { }

Add-Type -Namespace Sdk -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint genre);
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
[DllImport("user32.dll")] public static extern bool LockWorkStation();
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int pid);
'@

# ---------- Fenetres ouvertes ----------
$codeFenetres = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
namespace Sdk {
    public class Fenetre { public long Id; public int Pid; public string Titre; }
    public static class Fenetres {
        delegate bool Visite(IntPtr h, IntPtr p);
        [DllImport("user32.dll")] static extern bool EnumWindows(Visite v, IntPtr p);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int n);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint n);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr h, int n);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder t, int n);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out int pid);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int n, out int v, int taille);
        // Les memes fenetres que dans la barre des taches
        public static Fenetre[] Lister() {
            List<Fenetre> l = new List<Fenetre>();
            EnumWindows(delegate(IntPtr h, IntPtr p) {
                if (!IsWindowVisible(h)) return true;
                int style = GetWindowLong(h, -20);
                if ((style & 0x80) != 0 || (style & 0x08000000) != 0 || (GetWindow(h, 4) != IntPtr.Zero && (style & 0x40000) == 0)) return true;
                int cache; if (DwmGetWindowAttribute(h, 14, out cache, 4) >= 0 && cache != 0) return true;
                StringBuilder t = new StringBuilder(200); if (GetWindowText(h, t, 200) == 0) return true;
                Fenetre f = new Fenetre(); f.Id = h.ToInt64(); f.Titre = t.ToString(); GetWindowThreadProcessId(h, out f.Pid); l.Add(f);
                return true;
            }, IntPtr.Zero);
            return l.ToArray();
        }
        public static long Devant() { return GetForegroundWindow().ToInt64(); }
        public static int Processus(long id) { int pid; GetWindowThreadProcessId(new IntPtr(id), out pid); return pid; }
        public static void Montrer(long id) {
            foreach (Fenetre f in Lister()) if (f.Id == id) {
                IntPtr h = new IntPtr(id); if (IsIconic(h)) ShowWindow(h, 9);
                if (!SetForegroundWindow(h)) throw new Exception("Windows a refuse de la mettre devant.");
                return;
            }
            throw new Exception("Cette fenetre est fermee.");
        }
    }
}
'@
$fenetresOk = $false
try { Add-Type -TypeDefinition $codeFenetres; [void][Sdk.Fenetres]::Devant(); $fenetresOk = $true } catch { Noter "Fenetres indisponibles : $($_.Exception.Message)" }
$nomsAppli = @{}
# Nom affiche d'une appli, garde en memoire car le lire est lent
function Nommer-Appli($processus) {
    $n = $processus.ProcessName
    if (-not $nomsAppli.ContainsKey($n)) {
        $d = ''; try { $d = [string]$processus.MainModule.FileVersionInfo.FileDescription } catch { }
        if (-not $d.Trim()) { $d = $n }
        $nomsAppli[$n] = $d.Trim()
    }
    return $nomsAppli[$n]
}
$vuDevant = @{ id = [long]0; nom = '' }
function Lire-Devant {
    if (-not $fenetresOk) { return '' }
    try {
        $h = [Sdk.Fenetres]::Devant()
        if ($h -ne $vuDevant.id) { $vuDevant.nom = ''; $vuDevant.id = $h; if ($h) { $vuDevant.nom = (Get-Process -Id ([Sdk.Fenetres]::Processus($h)) -ErrorAction Stop).ProcessName } }
    } catch { $vuDevant.nom = '' }
    return $vuDevant.nom
}
function Lister-Fenetres {
    if (-not $fenetresOk) { return }
    $devant = [Sdk.Fenetres]::Devant()
    foreach ($f in [Sdk.Fenetres]::Lister()) {
        $q = Get-Process -Id $f.Pid -ErrorAction SilentlyContinue
        if (-not $q -or $q.Id -eq $PID) { continue }
        # Les applis du Store partagent toutes le meme programme : leur titre sert de nom
        $n = $f.Titre; if ($q.ProcessName -ne 'ApplicationFrameHost') { $n = Nommer-Appli $q }
        @{ id = [string]$f.Id; nom = $n; titre = $f.Titre; processus = $q.ProcessName; devant = $f.Id -eq $devant }
    }
}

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
        [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o);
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
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume {
        [PreserveSig] int F1(); [PreserveSig] int F2(); [PreserveSig] int F3(); [PreserveSig] int F4();
        [PreserveSig] int SetMasterVolumeLevelScalar(float n, IntPtr ctx);
        [PreserveSig] int F6();
        [PreserveSig] int GetMasterVolumeLevelScalar(out float n);
        [PreserveSig] int F8(); [PreserveSig] int F9(); [PreserveSig] int F10(); [PreserveSig] int F11();
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, IntPtr ctx);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m);
    }
    [ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISimpleAudioVolume {
        [PreserveSig] int SetMasterVolume(float n, IntPtr ctx);
        [PreserveSig] int GetMasterVolume(out float n);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, IntPtr ctx);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m);
    }
    [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionControl2 {
        [PreserveSig] int GetState(out int e);
        [PreserveSig] int F2(); [PreserveSig] int F3(); [PreserveSig] int F4(); [PreserveSig] int F5(); [PreserveSig] int F6();
        [PreserveSig] int F7(); [PreserveSig] int F8(); [PreserveSig] int F9(); [PreserveSig] int F10(); [PreserveSig] int F11();
        [PreserveSig] int GetProcessId(out uint pid);
        [PreserveSig] int IsSystemSoundsSession();
    }
    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionEnumerator {
        [PreserveSig] int GetCount(out int n);
        [PreserveSig] int GetSession(int i, [MarshalAs(UnmanagedType.IUnknown)] out object s);
    }
    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionManager2 {
        [PreserveSig] int F1(); [PreserveSig] int F2();
        [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator e);
    }
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Enumerateur { }
    [ComImport, Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9")] class Politique { }
    public class Sortie { public string Id; public string Nom; public bool Defaut; }
    public class SonAppli { public int Pid; public int Volume; public bool Muet; public bool Joue; }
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
        // flux : 0 = ce qu'on entend, 1 = micro
        static object Activer(int flux, string iid) {
            IMMDeviceEnumerator e = (IMMDeviceEnumerator)new Enumerateur(); IMMDevice d;
            if (e.GetDefaultAudioEndpoint(flux, flux == 1 ? 2 : 1, out d) < 0 || d == null) return null;
            Guid g = new Guid(iid); object o; Ok(d.Activate(ref g, 23, IntPtr.Zero, out o)); return o;
        }
        static IAudioEndpointVolume Reglage(int flux) { return (IAudioEndpointVolume)Activer(flux, "5CDF2C82-841E-4546-9722-0CF74078229A"); }
        // Rend -1 sans appareil, sinon le niveau de 0 a 100, plus 1000 si le son est coupe
        public static int Lire(int flux) {
            IAudioEndpointVolume v = Reglage(flux); if (v == null) return -1;
            float n; bool m; Ok(v.GetMasterVolumeLevelScalar(out n)); Ok(v.GetMute(out m));
            return (int)Math.Round(n * 100) + (m ? 1000 : 0);
        }
        public static void Regler(int flux, int niveau) {
            IAudioEndpointVolume v = Reglage(flux); if (v == null) throw new Exception("Aucun appareil audio.");
            Ok(v.SetMasterVolumeLevelScalar(Math.Max(0, Math.Min(100, niveau)) / 100f, IntPtr.Zero));
        }
        public static void Couper(int flux, bool oui) {
            IAudioEndpointVolume v = Reglage(flux); if (v == null) throw new Exception(flux == 1 ? "Aucun micro." : "Aucune sortie audio.");
            Ok(v.SetMute(oui, IntPtr.Zero));
        }
        static List<object> Sessions() {
            List<object> l = new List<object>();
            IAudioSessionManager2 g = (IAudioSessionManager2)Activer(0, "77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");
            if (g == null) return l;
            IAudioSessionEnumerator e; Ok(g.GetSessionEnumerator(out e));
            int n; Ok(e.GetCount(out n));
            for (int i = 0; i < n; i++) { object s; if (e.GetSession(i, out s) >= 0 && s != null) l.Add(s); }
            return l;
        }
        public static SonAppli[] Applis() {
            List<SonAppli> l = new List<SonAppli>();
            foreach (object s in Sessions()) {
                IAudioSessionControl2 c = (IAudioSessionControl2)s; ISimpleAudioVolume v = (ISimpleAudioVolume)s;
                int etat; uint pid; float n; bool m;
                if (c.GetState(out etat) < 0 || etat == 2 || c.IsSystemSoundsSession() == 0 || c.GetProcessId(out pid) < 0 || pid == 0) continue;
                Ok(v.GetMasterVolume(out n)); Ok(v.GetMute(out m));
                SonAppli a = new SonAppli(); a.Pid = (int)pid; a.Volume = (int)Math.Round(n * 100); a.Muet = m; a.Joue = etat == 1; l.Add(a);
            }
            return l.ToArray();
        }
        // niveau de 0 a 100, ou -1 pour ne changer que la coupure
        public static void ReglerAppli(int[] pids, int niveau, bool muet) {
            foreach (object s in Sessions()) {
                uint pid; if (((IAudioSessionControl2)s).GetProcessId(out pid) < 0 || Array.IndexOf(pids, (int)pid) < 0) continue;
                ISimpleAudioVolume v = (ISimpleAudioVolume)s;
                if (niveau >= 0) Ok(v.SetMasterVolume(Math.Min(100, niveau) / 100f, IntPtr.Zero));
                Ok(v.SetMute(muet, IntPtr.Zero));
            }
        }
        public static void Choisir(string id) {
            IPolicyConfig p = (IPolicyConfig)new Politique();
            for (int role = 0; role < 3; role++) Ok(p.SetDefaultEndpoint(id, role));
        }
    }
}
'@
try { Add-Type -TypeDefinition $codeAudio } catch { Write-Host "Le changement de sortie audio est indisponible : $($_.Exception.Message)" }

# Garde-fou : si la lecture du volume faisait planter le programme, elle serait coupee au lancement suivant
$essaiAudio = Join-Path $ici 'audio-essai'
$sonOk = $false
if (Test-Path $essaiAudio) { Noter 'Le reglage precis du volume a pose probleme la derniere fois : il est desactive.' }
else {
    try {
        [IO.File]::WriteAllText($essaiAudio, '1')
        [void][Sdk.Audio]::Lire(0); [void][Sdk.Audio]::Lire(1); [void][Sdk.Audio]::Applis()
        $sonOk = $true
    } catch { Noter "Reglage precis du volume indisponible : $($_.Exception.Message)" }
    Remove-Item $essaiAudio -Force -ErrorAction SilentlyContinue
}

# ---------- Saisie de texte et icones des applis ----------
$codeOutils = @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
namespace Sdk {
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemImageFactory { [PreserveSig] int GetImage(Taille t, int options, out IntPtr image); }
    [StructLayout(LayoutKind.Sequential)] public struct Taille { public int L; public int H; }
    [StructLayout(LayoutKind.Sequential)] public struct EnTete {
        public int biSize; public int biWidth; public int biHeight; public short biPlanes; public short biBitCount; public int biCompression;
        public int biSizeImage; public int biX; public int biY; public int biClrUsed; public int biClrImportant; public int couleur;
    }
    [StructLayout(LayoutKind.Sequential)] public struct ToucheClavier { public ushort vk; public ushort code; public uint options; public uint temps; public IntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] public struct Souris { public int x; public int y; public uint d; public uint options; public uint temps; public IntPtr extra; }
    [StructLayout(LayoutKind.Explicit)] public struct Union { [FieldOffset(0)] public ToucheClavier k; [FieldOffset(0)] public Souris m; }
    [StructLayout(LayoutKind.Sequential)] public struct Entree { public uint type; public Union u; }
    public static class Outils {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHCreateItemFromParsingName(string nom, IntPtr ctx, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory f);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
        [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr dc, IntPtr image, uint debut, uint lignes, byte[] octets, ref EnTete e, uint usage);
        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
        [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, Entree[] e, int taille);

        public static byte[] Icone(string id, int cote) {
            Guid g = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"); IShellItemImageFactory f;
            int hr = SHCreateItemFromParsingName(id.IndexOf(":\\") == 1 ? id : "shell:AppsFolder\\" + id, IntPtr.Zero, ref g, out f); if (hr < 0) Marshal.ThrowExceptionForHR(hr);
            Taille t = new Taille(); t.L = cote; t.H = cote; IntPtr h;
            hr = f.GetImage(t, 4, out h); if (hr < 0) Marshal.ThrowExceptionForHR(hr);
            IntPtr dc = GetDC(IntPtr.Zero);
            try {
                EnTete e = new EnTete(); e.biSize = 40; e.biWidth = cote; e.biHeight = -cote; e.biPlanes = 1; e.biBitCount = 32;
                byte[] o = new byte[cote * cote * 4];
                if (GetDIBits(dc, h, 0, (uint)cote, o, ref e, 0) == 0) throw new Exception("Icone illisible.");
                bool alpha = false; for (int i = 3; i < o.Length; i += 4) if (o[i] != 0) { alpha = true; break; }
                if (!alpha) for (int i = 3; i < o.Length; i += 4) o[i] = 255;
                using (Bitmap b = new Bitmap(cote, cote, PixelFormat.Format32bppPArgb)) {
                    BitmapData d = b.LockBits(new Rectangle(0, 0, cote, cote), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
                    Marshal.Copy(o, 0, d.Scan0, o.Length); b.UnlockBits(d);
                    using (MemoryStream m = new MemoryStream()) { b.Save(m, ImageFormat.Png); return m.ToArray(); }
                }
            } finally { ReleaseDC(IntPtr.Zero, dc); DeleteObject(h); }
        }
        // Secours si le presse-papiers est pris. Le temps d'attente evite que Windows 11 repete un caractere.
        public static void Ecrire(string texte) {
            texte = texte.Replace("\r\n", "\n");
            foreach (char c in texte) {
                Entree[] e = new Entree[2];
                for (int i = 0; i < 2; i++) {
                    e[i].type = 1;
                    if (c == '\n') e[i].u.k.vk = 13; else if (c == '\t') e[i].u.k.vk = 9; else { e[i].u.k.code = c; e[i].u.k.options = 4; }
                    if (i == 1) e[i].u.k.options |= 2;
                }
                if (SendInput(2, e, Marshal.SizeOf(typeof(Entree))) != 2) throw new Exception("Windows a refuse la saisie.");
                System.Threading.Thread.Sleep(20);
            }
        }
    }
}
'@
try { Add-Type -TypeDefinition $codeOutils -ReferencedAssemblies System.Drawing } catch { Noter "Saisie de texte et icones indisponibles : $($_.Exception.Message)" }

function Basculer([int]$flux) {
    if (-not $sonOk) { throw "Le réglage du son n'est pas disponible." }
    $n = [Sdk.Audio]::Lire($flux)
    if ($n -lt 0) { if ($flux) { throw 'Aucun micro.' } else { throw 'Aucune sortie audio.' } }
    [Sdk.Audio]::Couper($flux, $n -lt 1000)
    if ($flux) { $q = 'Micro' } else { $q = 'Son' }
    if ($n -lt 1000) { $script:retour = "$q coupé" } else { $script:retour = "$q activé" }
    Lire-Son
}
function Lire-Son {
    if (-not $sonOk) { return }
    try {
        $v = [Sdk.Audio]::Lire(0); $m = [Sdk.Audio]::Lire(1)
        if ($v -lt 0) { $etat.volume = $null; $etat.muet = $null } else { $etat.volume = $v % 1000; $etat.muet = $v -ge 1000 }
        if ($m -lt 0) { $etat.micro = $null } else { $etat.micro = $m -lt 1000 }
    } catch { }
}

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
    delete = 0x2E; up = 0x26; down = 0x28; left = 0x25; right = 0x27; home = 0x24; end = 0x23; pageup = 0x21; pagedown = 0x22; numplus = 0x6B; numminus = 0x6D; period = 0xBE; printscreen = 0x2C }
foreach ($n in 65..90) { $vk[([string][char]$n).ToLowerInvariant()] = $n }
foreach ($n in 0..9) { $vk["$n"] = 0x30 + $n }
foreach ($n in 1..24) { $vk["f$n"] = 0x6F + $n }
$etendues = 0x2C, 0x5B, 0x2E, 0x26, 0x28, 0x25, 0x27, 0x24, 0x23, 0x21, 0x22, 0xAD, 0xAE, 0xAF, 0xB0, 0xB1, 0xB3

function Test-Raccourci([string]$s) {
    $p = $s.Split('+')
    foreach ($m in @($p | Select-Object -SkipLast 1)) { if ('ctrl', 'alt', 'shift', 'win' -cnotcontains $m) { return $false } }
    $f = $p[$p.Length - 1]
    return ($vk.ContainsKey($f) -and ('ctrl', 'alt', 'shift', 'win' -cnotcontains $f))
}
# Les jeux lisent le code materiel de la touche et non son nom ; les touches multimedia n'en ont pas besoin
function Code-Materiel([int]$c) { if ($c -ge 0xA6) { return [byte]0 }; if ($c -eq 0x2C) { return [byte]0x37 }; return [byte]([Sdk.Win]::MapVirtualKey($c, 0) -band 0xFF) }
function Presser([int[]]$codes) {
    $faits = @()
    try {
        foreach ($c in $codes) {
            $e = 0; if ($etendues -contains $c) { $e = 1 }
            [Sdk.Win]::keybd_event([byte]$c, (Code-Materiel $c), $e, [UIntPtr]::Zero); $faits = @($c) + $faits
        }
        # Relache trop vite, une appli lente voit la lettre sans le Ctrl et un jeu ne voit rien
        if ($codes.Count -gt 1 -or $codes[0] -lt 0xA6) { Start-Sleep -Milliseconds 50 }
    } finally {
        foreach ($c in $faits) {
            $e = 2; if ($etendues -contains $c) { $e = 3 }
            [Sdk.Win]::keybd_event([byte]$c, (Code-Materiel $c), $e, [UIntPtr]::Zero)
        }
    }
}
function Raccourci([string]$s) { Presser @($s.Split('+') | ForEach-Object { $vk[$_] }) }

# ---------- Actions ----------
function Ouvrir-App([string]$id) { Start-Process 'explorer.exe' -ArgumentList "`"shell:AppsFolder\$id`"" }
function Trouver-App([string]$motif) { @($etat.apps | Where-Object { $_.nom -like $motif })[0] }
$applisJeu = @{ steam = 'Steam'; discord = 'Discord'; epic = 'Epic Games Launcher'; xbox = 'Xbox' }
function Ouvrir-Jeu([string]$n) {
    $a = Trouver-Lanceur $n
    if ($a) { if ($a -match '^[A-Za-z]:\\') { Start-Process -FilePath $a -WorkingDirectory (Split-Path -Parent $a) } else { Ouvrir-App $a }; return }
    if ($liensJeu[$n] -and (Test-Path "Registry::HKEY_CLASSES_ROOT\$($liensJeu[$n][0])\shell\open\command")) { Start-Process $liensJeu[$n][1]; return }
    throw "$($applisJeu[$n]) est introuvable sur ce PC."
}
$liensJeu = @{ steam = @('steam', 'steam://open/main'); epic = @('com.epicgames.launcher', 'com.epicgames.launcher://store') }
$exeJeu = @{ steam = 'steam.exe'; epic = 'EpicGamesLauncher.exe' }
# Un lanceur n'est pas toujours dans le menu Demarrer sous le nom attendu : on cherche aussi son programme
function Trouver-Exe([string]$n) {
    $exe = $exeJeu[$n]; if (-not $exe) { return '' }
    $l = @()
    $c = ''; try { $c = [string](Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$($liensJeu[$n][0])\shell\open\command" -ErrorAction Stop).GetValue('') } catch { }
    if ($c -match '^"([^"]+)"' -or $c -match '^(.+?\.exe)') { $l += $Matches[1] }
    $l += @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($exe)) -ErrorAction SilentlyContinue | ForEach-Object { $_.Path })
    if ($n -eq 'steam') { $d = Dossier-Steam; if ($d) { $l += Join-Path $d $exe } }
    else {
        $d = @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:ProgramW6432 | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Epic Games' })
        foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node', 'HKLM:\SOFTWARE', 'HKCU:\SOFTWARE') {
            $d += @(Get-ItemProperty "$k\Microsoft\Windows\CurrentVersion\Uninstall\*" -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Epic Games*' -and $_.InstallLocation } | ForEach-Object { ([string]$_.InstallLocation).Trim('"') })
        }
        foreach ($x in $d) { foreach ($b in 'Win64', 'Win32') { $l += "$($x.TrimEnd('\'))\Launcher\Portal\Binaries\$b\$exe" } }
    }
    foreach ($x in $l) { if ($x -and (Split-Path -Leaf $x) -eq $exe -and (Test-Path -LiteralPath $x)) { return [string]$x } }
    return ''
}
# Renvoie le numero de l'appli pour Windows, ou a defaut le chemin du programme
function Trouver-Lanceur([string]$n) {
    $a = Trouver-App $applisJeu[$n]
    if (-not $a -and $n -eq 'epic') { $a = Trouver-App '*Epic Games*' }
    if ($a) { return [string]$a.id }
    return (Trouver-Exe $n)
}
# ---------- Derniere minute de jeu, gardee en video par la Xbox Game Bar de Windows ----------
$reglagesMinute = @(
    @('HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'AppCaptureEnabled', 1), @('HKCU:\System\GameConfigStore', 'GameDVR_Enabled', 1),
    @('HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'HistoricalBufferLengthUnit', 1), @('HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'HistoricalBufferLength', 60),
    @('HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'HistoricalCaptureEnabled', 1))
$clip = @{ fin = [DateTime]::MinValue; prochain = [DateTime]::MinValue; depuis = [DateTime]::MinValue; n = 0; ok = $false; texte = '' }
function Lire-Registre([string]$cle, [string]$nom) { try { return (Get-ItemProperty -LiteralPath $cle -Name $nom -ErrorAction Stop).$nom } catch { return $null } }
function Dossier-Clips {
    $v = Lire-Registre 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' '{EDC0FE71-98D8-4F4A-B920-C8DC133CB165}'
    if ($v) { return [Environment]::ExpandEnvironmentVariables([string]$v) }
    return (Join-Path ([Environment]::GetFolderPath('MyVideos')) 'Captures')
}
# Windows ne filme en continu que si c'est active : la premiere pression s'en charge. Renvoie vrai si c'etait deja pret.
function Preparer-Minute {
    if ((Lire-Registre 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR') -eq 0) { throw 'Un réglage de ce PC interdit de filmer les jeux.' }
    $pret = $true
    foreach ($x in $reglagesMinute) {
        if ((Lire-Registre $x[0] $x[1]) -eq $x[2]) { continue }
        $pret = $false
        if (-not (Test-Path -LiteralPath $x[0])) { [void](New-Item -Path $x[0] -Force) }
        [void](New-ItemProperty -LiteralPath $x[0] -Name $x[1] -Value $x[2] -PropertyType DWord -Force)
    }
    return $pret
}
function Garder-Minute {
    if (-not (Preparer-Minute)) { $script:retour = 'C''est activé : Windows garde maintenant la dernière minute de tes jeux. Relance ton jeu, puis touche ce bouton après un beau moment.'; return }
    $clip.depuis = [DateTime]::UtcNow; $clip.fin = $clip.depuis.AddSeconds(20); $clip.prochain = $clip.depuis.AddSeconds(1)
    Raccourci 'win+alt+g'
    $script:retour = 'Vidéo demandée…'
}
# Dit la verite a l'iPad : la video est-elle vraiment arrivee dans le dossier ?
function Guetter-Clip {
    $t = [DateTime]::UtcNow
    if ($clip.fin -eq [DateTime]::MinValue -or $t -lt $clip.prochain) { return }
    $clip.prochain = $t.AddSeconds(1)
    $f = @(Get-ChildItem -LiteralPath (Dossier-Clips) -Filter '*.mp4' -ErrorAction SilentlyContinue | Where-Object { $_.CreationTimeUtc -ge $clip.depuis })[0]
    if ($f) { $clip.ok = $true; $clip.texte = 'Vidéo gardée dans Vidéos > Captures' }
    elseif ($t -gt $clip.fin) { $clip.ok = $false; $clip.texte = 'Aucune vidéo enregistrée. Le jeu doit être au premier plan, et lancé après la première pression sur ce bouton.' }
    else { return }
    $clip.fin = [DateTime]::MinValue; $clip.n++
}

# ---------- Jeux installes, lus dans les dossiers des lanceurs ----------
function Dossier-Steam {
    foreach ($x in @(@('HKCU:\Software\Valve\Steam', 'SteamPath'), @('HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'InstallPath'))) {
        $v = Lire-Registre $x[0] $x[1]; if ($v -and (Test-Path -LiteralPath $v)) { return ([string]$v).Replace('/', '\') }
    }
}
function Dossiers-Epic {
    $l = @()
    foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node', 'HKLM:\SOFTWARE', 'HKCU:\SOFTWARE') {
        $v = Lire-Registre "$k\Epic Games\EpicGamesLauncher" 'AppDataPath'; if ($v) { $l += Join-Path $v 'Manifests' }
        $v = Lire-Registre "$k\Epic Games\EOS" 'ModSdkMetadataDir'; if ($v) { $l += ([string]$v).Replace('/', '\') }
    }
    $l += Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    $vus = @{}; foreach ($x in $l) { $x = $x.TrimEnd('\'); if (-not $vus[$x] -and (Test-Path -LiteralPath $x)) { $vus[$x] = $true; $x } }
}
function Dossiers-Xbox { foreach ($d in [IO.DriveInfo]::GetDrives()) { if ($d.DriveType -eq 'Fixed' -and $d.IsReady) { $x = Join-Path $d.Name 'XboxGames'; if (Test-Path -LiteralPath $x) { $x } } } }
function Lire-Vdf([string]$texte, [string]$nom) { foreach ($m in [regex]::Matches($texte, "(?im)^\s*`"$nom`"\s+`"((?:[^`"\\]|\\.)*)`"")) { $m.Groups[1].Value -replace '\\(.)', '$1' } }
function Jeux-Steam([string]$base) {
    $dossiers = @($base); $vdf = Join-Path $base 'steamapps/libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) { $dossiers += @(Lire-Vdf ([IO.File]::ReadAllText($vdf, $utf8)) 'path') }
    $vus = @{}
    foreach ($d in $dossiers) {
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $d 'steamapps') -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
            try {
                $t = [IO.File]::ReadAllText($f.FullName, $utf8)
                $id = @(Lire-Vdf $t 'appid')[0]; $nom = @(Lire-Vdf $t 'name')[0]; $fait = @(Lire-Vdf $t 'StateFlags')[0]
                # 4 = installe en entier ; 228980 et les Proton sont des outils de Steam
                if ($id -notmatch '^\d{1,10}\z' -or -not $nom -or -not ([long]$fait -band 4) -or $id -eq '228980' -or $nom -match '^(Proton |Steam Linux Runtime|Steamworks )' -or $vus[$id]) { continue }
                $vus[$id] = $true; @{ id = "steam:$id"; nom = $nom; lanceur = 'steam'; lancer = "steam://rungameid/$id"; image = $id }
            } catch { }
        }
    }
}
function Jeux-Epic([string]$dossier) {
    foreach ($f in @(Get-ChildItem -LiteralPath $dossier -Filter '*.item' -ErrorAction SilentlyContinue)) {
        try {
            $m = [IO.File]::ReadAllText($f.FullName, $utf8) | ConvertFrom-Json
            if (-not $m.AppName -or -not $m.DisplayName -or $m.bIsIncompleteInstall -eq $true -or -not (Test-Path -LiteralPath $m.InstallLocation)) { continue }
            if (($m.AppCategories -and $m.AppCategories -notcontains 'games') -or ($m.MainGameAppName -and $m.MainGameAppName -ne $m.AppName)) { continue }
            $exe = ''; if ($m.LaunchExecutable) { $exe = [IO.Path]::GetFullPath((Join-Path $m.InstallLocation $m.LaunchExecutable)); if (-not (Test-Path -LiteralPath $exe)) { continue } }
            $quoi = (@($m.CatalogNamespace, $m.CatalogItemId, $m.AppName) | Where-Object { $_ } | ForEach-Object { [Uri]::EscapeDataString([string]$_) }) -join '%3A'
            @{ id = "epic:$($m.AppName)"; nom = [string]$m.DisplayName; lanceur = 'epic'; lancer = "com.epicgames.launcher://apps/${quoi}?action=launch&silent=true"; image = $exe }
        } catch { }
    }
}
# Liste de secours tenue par Epic, sans le nom exact des jeux : celui du dossier le remplace
function Jeux-Epic-Secours {
    try { $d = [IO.File]::ReadAllText((Join-Path $env:ProgramData 'Epic\UnrealEngineLauncher\LauncherInstalled.dat'), $utf8) | ConvertFrom-Json } catch { return }
    $vus = @{}
    foreach ($m in @($d.InstallationList)) {
        if (-not $m.AppName -or -not $m.InstallLocation -or $m.AppName -like 'UE_*' -or $vus[$m.InstallLocation] -or -not (Test-Path -LiteralPath $m.InstallLocation)) { continue }
        $vus[$m.InstallLocation] = $true
        $quoi = (@($m.NamespaceId, $m.ItemId, $m.AppName) | Where-Object { $_ } | ForEach-Object { [Uri]::EscapeDataString([string]$_) }) -join '%3A'
        @{ id = "epic:$($m.AppName)"; nom = (Split-Path -Leaf $m.InstallLocation.TrimEnd('\', '/')); lanceur = 'epic'; lancer = "com.epicgames.launcher://apps/${quoi}?action=launch&silent=true"; image = '' }
    }
}
function Jeux-Xbox([string[]]$dossiers) {
    foreach ($d in $dossiers) {
        foreach ($f in @(Get-ChildItem -LiteralPath $d -Directory -ErrorAction SilentlyContinue)) {
            try {
                $x = New-Object Xml.XmlDocument; $x.Load((Join-Path $f.FullName 'Content/MicrosoftGame.config')); $nom = $x.DocumentElement.SelectSingleNode("*[local-name()='Identity']").GetAttribute('Name')
                $a = @($etat.apps | Where-Object { $nom -and $_.id.StartsWith("${nom}_") })[0]
                if ($a) { @{ id = "xbox:$nom"; nom = $a.nom; lanceur = 'xbox'; lancer = ''; image = $a.id } }
            } catch { }
        }
    }
}
$jeux = @{ quand = [DateTime]::MinValue; liste = @(); steam = ''; xbox = @(); presents = @{} }
function Lire-Jeux {
    if (([DateTime]::UtcNow - $jeux.quand).TotalSeconds -lt 20) { return }
    $jeux.steam = Dossier-Steam; $jeux.xbox = @(Dossiers-Xbox); $l = @()
    if ($jeux.steam) { $l += @(Jeux-Steam $jeux.steam) }
    $vus = @{}; foreach ($d in @(Dossiers-Epic)) { foreach ($x in @(Jeux-Epic $d)) { if (-not $vus[$x.id]) { $vus[$x.id] = $true; $l += $x } } }
    if (-not $vus.Count) { $l += @(Jeux-Epic-Secours) }
    if ($jeux.xbox.Count) { $l += @(Jeux-Xbox $jeux.xbox) }
    $q = @{}; foreach ($n in 'steam', 'epic', 'xbox') { $q[$n] = [bool](@($l | Where-Object { $_.lanceur -eq $n }).Count -or (Trouver-Lanceur $n)) }
    if ($jeux.steam) { $q.steam = $true }; if ($jeux.xbox.Count) { $q.xbox = $true }; $jeux.presents = $q
    $jeux.liste = @($l | Sort-Object { $_.nom }); $jeux.quand = [DateTime]::UtcNow
}
function Trouver-Jeu([string]$id) { Lire-Jeux; return @($jeux.liste | Where-Object { $_.id -ceq $id })[0] }
function Lancer-Jeu($j) { if ($j.lanceur -eq 'xbox') { Ouvrir-App $j.image } else { Start-Process $j.lancer } }
$imagesJeu = @{}
function Image-Jeu($j) {
    if ($j.lanceur -ne 'steam') {
        if (-not $j.image) { return $null }
        if (-not $imagesJeu.ContainsKey($j.id)) { try { $imagesJeu[$j.id] = [Sdk.Outils]::Icone($j.image, 256) } catch { $imagesJeu[$j.id] = $null } }
        return $imagesJeu[$j.id]
    }
    # Steam range l'affiche dans un dossier par jeu, ou a cote dans ses anciennes versions
    $c = Join-Path $jeux.steam 'appcache/librarycache'; $f = Join-Path $c "$($j.image)_library_600x900.jpg"
    if (-not (Test-Path -LiteralPath $f)) {
        $f = ''; $tous = @(Get-ChildItem -LiteralPath (Join-Path $c $j.image) -Recurse -Filter '*.jpg' -ErrorAction SilentlyContinue)
        foreach ($n in 'library_600x900.jpg', 'library_capsule.jpg', 'header.jpg', 'library_header.jpg') { $x = @($tous | Where-Object { $_.Name -eq $n })[0]; if ($x) { $f = $x.FullName; break } }
    }
    if ($f) { return [IO.File]::ReadAllBytes($f) }
}
$commandes = @{
    'deezer'      = {
        $a = Trouver-App 'Deezer*'
        if ($a) { Ouvrir-App $a.id }
        elseif (Test-Path 'Registry::HKEY_CLASSES_ROOT\deezer') { Start-Process 'deezer://' }
        else { Start-Process 'https://www.deezer.com/' }
    }
    'steam'       = { Ouvrir-Jeu 'steam' }
    'discord'     = { Ouvrir-Jeu 'discord' }
    'epic'        = { Ouvrir-Jeu 'epic' }
    'xbox'        = { Ouvrir-Jeu 'xbox' }
    'minute'      = { Garder-Minute }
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
    'micro'       = { Basculer 1 }
    'calculatrice' = { Start-Process 'calc.exe' }
    'bloc-notes'  = { Start-Process 'notepad.exe' }
    'ecran-noir'  = { [void][Sdk.Win]::PostMessage([IntPtr]0xFFFF, 0x0112, [IntPtr]0xF170, [IntPtr]2) }
    'veille'      = { Add-Type -AssemblyName System.Windows.Forms; [void][Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false) }
    'redemarrer'  = { Start-Process 'shutdown.exe' -ArgumentList '/r /t 5' -WindowStyle Hidden }
    'eteindre'    = { Start-Process 'shutdown.exe' -ArgumentList '/s /t 5' -WindowStyle Hidden }
    'annuler-arret' = { Start-Process 'shutdown.exe' -ArgumentList '/a' -WindowStyle Hidden }
    'explorateur' = { Start-Process 'explorer.exe' }
    'bureau'      = { Raccourci 'win+d' }
    'capture'     = { Raccourci 'win+shift+s' }
    'taches'      = { Raccourci 'ctrl+shift+esc' }
    'verrouiller' = { if (-not [Sdk.Win]::LockWorkStation()) { throw 'Windows a refusé le verrouillage.' } }
}
# Sans cela, Windows ouvre l'appli derriere les autres fenetres quand la demande vient d'un programme cache
function Passer-Devant {
    # Menu Demarrer ou recherche ouverts : Windows refuse de montrer autre chose tant qu'ils ne sont pas fermes
    if ('SearchHost', 'SearchApp', 'StartMenuExperienceHost' -contains (Lire-Devant)) { Presser 0x1B; Start-Sleep -Milliseconds 200 }
    [Sdk.Win]::keybd_event(0, 0, 0, [UIntPtr]::Zero); [Sdk.Win]::keybd_event(0, 0, 2, [UIntPtr]::Zero); [void][Sdk.Win]::AllowSetForegroundWindow(-1)
}

# Windows 11 laisse parfois la nouvelle fenetre derriere, par exemple quand le menu Demarrer est ouvert : on la guette et on la met devant
$guet = @{ retenir = [DateTime]::MinValue; devant = [long]0; fin = [DateTime]::MinValue; prochain = [DateTime]::MinValue; avant = @{} }
function Attendre-Fenetre {
    if (-not $fenetresOk) { return }
    $guet.devant = [Sdk.Fenetres]::Devant(); $guet.avant = @{}; foreach ($f in [Sdk.Fenetres]::Lister()) { $guet.avant[$f.Id] = $true }
    $guet.prochain = [DateTime]::UtcNow.AddMilliseconds(400); $guet.retenir = [DateTime]::UtcNow.AddSeconds(8); $guet.fin = [DateTime]::UtcNow.AddSeconds(20)
}
function Guetter-Fenetre {
    $t = [DateTime]::UtcNow
    if ($t -gt $guet.fin -or $t -lt $guet.prochain) { return }
    $guet.prochain = $t.AddMilliseconds(300)
    $f = @([Sdk.Fenetres]::Lister() | Where-Object { -not $guet.avant.ContainsKey($_.Id) -and $_.Pid -ne $PID })[0]
    if (-not $f) {
        # L'appli etait deja ouverte et vient de passer devant : plus rien a attendre
        $h = [Sdk.Fenetres]::Devant(); if ($h -ne $guet.devant -and $guet.avant.ContainsKey($h)) { $guet.fin = [DateTime]::MinValue }
        return
    }
    if ([Sdk.Fenetres]::Processus([Sdk.Fenetres]::Devant()) -ne $f.Pid) { Passer-Devant; try { [Sdk.Fenetres]::Montrer($f.Id) } catch { return } }
    $guet.fin = [DateTime]::MinValue
}

# Une suite est un texte : une etape par ligne, « type:valeur » ou « pause:millisecondes »
function Lire-Suite([string]$texte) {
    $l = @()
    foreach ($ligne in ($texte -split "`n")) {
        if (-not $ligne.Trim()) { continue }
        $i = $ligne.IndexOf(':'); if ($i -lt 1) { throw 'Etape invalide.' }
        $t = $ligne.Substring(0, $i); $v = $ligne.Substring($i + 1).TrimEnd("`r")
        if ($t -ceq 'pause') { if ($v -notmatch '^\d{1,5}\z' -or [int]$v -gt 30000) { throw 'Pause invalide.' } }
        elseif ('suite', 'page', 'minuteur' -ccontains $t -or -not (Test-Action $t $v)) { throw "Etape invalide : $t." }
        $l += , @($t, $v)
    }
    if (-not $l.Count -or $l.Count -gt 20) { throw 'Une suite compte de 1 a 20 etapes.' }
    return , $l
}
$afaire = New-Object Collections.ArrayList
# Le texte est colle : tape lettre par lettre, il arrive abime dans le Bloc-notes de Windows 11
function Ecrire-Texte([string]$t) {
    try { Copier-Texte $t } catch { [Sdk.Outils]::Ecrire($t); return }
    Start-Sleep -Milliseconds 50; Raccourci 'ctrl+v'; Start-Sleep -Milliseconds 400
}
function Lancer-Suite([string]$texte) {
    $quand = [DateTime]::UtcNow
    $afaire.Clear()
    foreach ($e in (Lire-Suite $texte)) {
        if ($e[0] -ceq 'pause') { $quand = $quand.AddMilliseconds([int]$e[1]) }
        else { [void]$afaire.Add(@{ quand = $quand; b = @{ type = $e[0]; valeur = $e[1]; nom = 'Suite' } }); $quand = $quand.AddMilliseconds(150) }
    }
}
function Executer($b) {
    if ('app', 'site', 'deezer' -ccontains $b.type -or ($b.type -ceq 'commande' -and 'deezer', 'vscode', 'explorateur', 'calculatrice', 'bloc-notes', 'steam', 'discord', 'epic', 'xbox' -ccontains $b.valeur)) { Passer-Devant; Attendre-Fenetre }
    switch -CaseSensitive ($b.type) {
        'commande'  { & $commandes[$b.valeur] }
        'app'       { Ouvrir-App $b.valeur }
        'site'      { Start-Process $b.valeur }
        'raccourci' { Raccourci $b.valeur }
        'audio'     { Choisir-Sortie $b.valeur }
        'texte'     { Ecrire-Texte $b.valeur }
        'suite'     { Lancer-Suite $b.valeur }
        'deezer'    { $d = $b.valeur.Split(':'); Lancer-Deezer $d[0] $d[1] }
    }
}

# ---------- Deezer ----------
Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$apiDeezer = 'https://api.deezer.com'
$web = New-Object Net.Http.HttpClient
$web.Timeout = [TimeSpan]::FromSeconds(8)
$web.MaxResponseContentBufferSize = 4MB

$appliDeezer = 'Deezer'
$scriptRelance = {
    param($etat, $appli, $avant)
    # L'appli Deezer ouvre parfois la page sans lancer la musique : on appuie alors sur son bouton « Ecouter »
    try { Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes } catch { $etat.relance = 'indisponible'; return }
    $A = [Windows.Automation.AutomationElement]; $etat.relance = 'attente'
    $depart = [DateTime]::UtcNow
    while (([DateTime]::UtcNow - $depart).TotalSeconds -lt 25) {
        Start-Sleep -Milliseconds 1000
        $m = $etat.media
        if ($m -and $m.joue -and $m.titre -cne $avant) { $etat.relance = 'demarre seul'; return }
        if (([DateTime]::UtcNow - $depart).TotalSeconds -lt 5) { continue }
        try {
            $ids = @(Get-Process -Name $appli -ErrorAction SilentlyContinue | ForEach-Object Id)
            foreach ($f in $A::RootElement.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
                if ($ids -notcontains $f.Current.ProcessId) { continue }
                $bas = $f.Current.BoundingRectangle.Bottom - 110
                $c = New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty, [Windows.Automation.ControlType]::Button)
                $choix = $null; $aire = 0; $noms = @()
                foreach ($b in $f.FindAll('Descendants', $c)) {
                    $q = $b.Current; $z = $q.BoundingRectangle
                    if ($noms.Count -lt 15 -and $q.Name) { $noms += $q.Name.Substring(0, [Math]::Min(25, $q.Name.Length)) }
                    # Le lecteur du bas relancerait l'ancien titre : on ne prend que les boutons de la page
                    if ($q.Name -notmatch '^(Écouter|Lire|Lecture|Jouer|Lancer|Tout lire|Mettre en lecture|Play|Listen)\b' -or $z.IsEmpty -or $z.Bottom -gt $bas) { continue }
                    if ($z.Width * $z.Height -gt $aire) { $aire = $z.Width * $z.Height; $choix = $b }
                }
                if ($choix) {
                    $choix.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
                    $etat.relance = "bouton $($choix.Current.Name)"; return
                }
            }
        } catch { $etat.relance = "erreur $($_.Exception.Message)" }
    }
    if ($etat.relance -eq 'attente') { $etat.relance = "bouton introuvable parmi : $($noms -join ', ')" }
}
function Lancer-Deezer([string]$type, [string]$id) {
    $chemin = "www.deezer.com/$type/${id}?autoplay=true"
    if ((Trouver-App 'Deezer*') -or (Test-Path 'Registry::HKEY_CLASSES_ROOT\deezer')) {
        try {
            Start-Process "deezer://$chemin"
            if ($script:relanceur) { [void]$script:relanceur.BeginStop($null, $null) }
            $avant = ''; if ($etat.media) { $avant = $etat.media.titre }
            $script:relanceur = [PowerShell]::Create()
            [void]$script:relanceur.AddScript($scriptRelance).AddArgument($etat).AddArgument($appliDeezer).AddArgument($avant)
            [void]$script:relanceur.BeginInvoke()
            return
        } catch { }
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

function Test-Action([string]$type, [string]$valeur) {
    switch -CaseSensitive ($type) {
        'commande'  { return $commandes.ContainsKey($valeur) }
        'app'       { return $valeur -and $valeur -notmatch '["\r\n]' }
        'site'      { $u = $null; return [Uri]::TryCreate($valeur, [UriKind]::Absolute, [ref]$u) -and ('http', 'https' -contains $u.Scheme) }
        'raccourci' { return Test-Raccourci $valeur }
        'audio'     { return $valeur -match '^\{0\.0\.0\.\d+\}\.\{[0-9a-f-]{36}\}\z' }
        'texte'     { return $valeur.Length -gt 0 }
        'deezer'    { return $valeur -cmatch '^(track|album|playlist):[0-9]{1,20}\z' }
        'page'      { return $valeur.Length -ge 1 -and $valeur.Length -le 20 }
        'minuteur'  { return $valeur -match '^\d{1,3}\z' -and [int]$valeur -ge 1 }
        'suite'     { try { [void](Lire-Suite $valeur); return $true } catch { return $false } }
    }
    return $false
}
function Verifier-Config([string]$texte) {
    $c = $texte | ConvertFrom-Json
    $pages = @($c.pages)
    if ($pages.Count -lt 1 -or $pages.Count -gt 8) { throw 'Nombre de pages invalide.' }
    foreach ($p in $pages) {
        if ($p.nom -isnot [string] -or $p.nom.Length -gt 20) { throw 'Nom de page invalide.' }
        if (@($p.boutons).Count -ne 15) { throw 'Page invalide.' }
        if ($null -ne $p.suit -and ($p.suit -isnot [string] -or $p.suit -notmatch '^[^"\\/:*?<>|\r\n]{0,60}\z')) { throw 'Appli de la page invalide.' }
        foreach ($b in $p.boutons) {
            if ($null -eq $b) { continue }
            foreach ($k in 'id', 'nom', 'icone', 'couleur', 'type', 'valeur') { if ($b.$k -isnot [string]) { throw 'Touche invalide.' } }
            if ($b.id -cnotmatch '^[a-z0-9]{2,20}\z' -or $b.nom.Length -gt 40 -or $b.valeur.Length -gt 4000) { throw 'Touche invalide.' }
            if ($b.couleur -cnotmatch '^#[0-9a-f]{6}\z') { throw 'Couleur invalide.' }
            $ok = Test-Action $b.type $b.valeur
            if (-not $ok) { throw "L'action de la touche « $($b.nom) » est invalide." }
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
# Le fichier est ecrit a cote, pousse jusqu'au disque, puis mis en place d'un coup : une coupure de courant ne peut pas l'abimer.
# La version d'avant reste dans touches-secours.json.
$secours = Join-Path $ici 'touches-secours.json'
function Garder-Touches([string]$t) {
    $tmp = "$fichier.tmp"; $o = $utf8.GetBytes($t)
    $f = New-Object IO.FileStream $tmp, ([IO.FileMode]::Create)
    try { $f.Write($o, 0, $o.Length); $f.Flush($true) } finally { $f.Dispose() }
    if (Test-Path $fichier) { [IO.File]::Replace($tmp, $fichier, $secours) } else { [IO.File]::Move($tmp, $fichier) }
}
if (-not (Test-Path $fichier)) {
    if (Test-Path $secours) { Copy-Item $secours $fichier } else { Copy-Item (Join-Path $ici 'touches-depart.json') $fichier }
}
try { Adopter ([IO.File]::ReadAllText($fichier, $utf8)) }
catch {
    Noter "touches.json est illisible ($($_.Exception.Message)). Il est garde sous touches-abime.json."
    Move-Item $fichier (Join-Path $ici 'touches-abime.json') -Force
    try { Adopter ([IO.File]::ReadAllText($secours, $utf8)); Copy-Item $secours $fichier; Noter 'Les touches viennent de la copie de secours.' }
    catch { Copy-Item (Join-Path $ici 'touches-depart.json') $fichier; Adopter ([IO.File]::ReadAllText($fichier, $utf8)); Noter 'Les touches de depart sont remises.' }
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
        Garder-Touches $t
    } catch { Write-Host "La touche audio n'a pas pu etre ajoutee : $($_.Exception.Message)"; Adopter $avant }
}

# Version 3 des touches : complete la page Raccourcis et ajoute les nouvelles pages, sans changer l'existant
if ([int]$script:config.maj -lt 3) {
    $avant = $script:configTexte
    try {
        $c = $avant | ConvertFrom-Json
        $depart = [IO.File]::ReadAllText((Join-Path $ici 'touches-depart.json'), $utf8) | ConvertFrom-Json
        $pages = New-Object Collections.ArrayList
        foreach ($p in $c.pages) { [void]$pages.Add($p) }
        foreach ($n in @($depart.pages | Select-Object -Skip 1)) {
            $deja = @($pages | Where-Object { $_.nom -eq $n.nom })[0]
            if (-not $deja) { if ($pages.Count -lt 8) { [void]$pages.Add($n) }; continue }
            if ($n.nom -ne 'Raccourcis') { continue }
            $valeurs = @($deja.boutons | Where-Object { $_ } | ForEach-Object { $_.valeur })
            $neuves = @($n.boutons | Where-Object { $_.type -eq 'raccourci' -and $valeurs -notcontains $_.valeur -and $_.id -like 'rac*' })
            $k = 0
            for ($i = 0; $i -lt 15 -and $k -lt $neuves.Count; $i++) { if ($null -eq $deja.boutons[$i]) { $deja.boutons[$i] = $neuves[$k]; $k++ } }
        }
        $c.pages = $pages.ToArray()
        $c | Add-Member -NotePropertyName maj -NotePropertyValue 3 -Force
        $t = ConvertTo-Json -InputObject $c -Depth 8
        Adopter $t
        Copy-Item $fichier (Join-Path $ici 'touches-avant-maj.json') -Force
        Garder-Touches $t
    } catch { Write-Host "Les nouveaux raccourcis n'ont pas pu etre ajoutes : $($_.Exception.Message)"; Adopter $avant }
}

# Versions 4 et 5 des touches : ajoutent les pages Outils et Jeux
foreach ($ajout in @(@{ maj = 4; nom = 'Outils' }, @{ maj = 5; nom = 'Jeux' })) {
    if ([int]$script:config.maj -ge $ajout.maj) { continue }
    $avant = $script:configTexte
    try {
        $c = $avant | ConvertFrom-Json
        $n = @(([IO.File]::ReadAllText((Join-Path $ici 'touches-depart.json'), $utf8) | ConvertFrom-Json).pages | Where-Object { $_.nom -eq $ajout.nom })[0]
        $pages = @($c.pages)
        if ($n -and $pages.Count -lt 8 -and -not ($pages | Where-Object { $_.nom -eq $ajout.nom })) { $pages += $n }
        $c.pages = $pages
        $c | Add-Member -NotePropertyName maj -NotePropertyValue $ajout.maj -Force
        $t = ConvertTo-Json -InputObject $c -Depth 8
        Adopter $t
        Copy-Item $fichier (Join-Path $ici 'touches-avant-maj.json') -Force
        Garder-Touches $t
    } catch { Noter "La page $($ajout.nom) n'a pas pu etre ajoutee : $($_.Exception.Message)"; Adopter $avant }
}

# Version 6 des touches : « Garder le clip » devient « Derniere minute », qui active aussi l'enregistrement en continu
if ([int]$script:config.maj -lt 6) {
    $avant = $script:configTexte
    try {
        $c = $avant | ConvertFrom-Json
        foreach ($p in $c.pages) { foreach ($b in $p.boutons) { if ($b -and $b.type -ceq 'raccourci' -and $b.valeur -ceq 'win+alt+g') { $b.type = 'commande'; $b.valeur = 'minute'; if ($b.nom -ceq 'Garder le clip') { $b.nom = 'Dernière minute' } } } }
        $c | Add-Member -NotePropertyName maj -NotePropertyValue 6 -Force
        $t = ConvertTo-Json -InputObject $c -Depth 8
        Adopter $t
        Copy-Item $fichier (Join-Path $ici 'touches-avant-maj.json') -Force
        Garder-Touches $t
    } catch { Noter "La touche Derniere minute n'a pas pu etre ajoutee : $($_.Exception.Message)"; Adopter $avant }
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
$etat = [hashtable]::Synchronized(@{ cpu = $null; ram = $null; gpu = $null; disque = $null; apps = @(); pret = $false; media = $null; pochette = $null; pochetteType = ''; ips = @(); volume = $null; muet = $null; micro = $null; montee = 0; descente = 0; batterie = $null; secteur = $true; allume = 0; relance = $null; parefeu = ''; verifier = $true; demande = $null })
$fond = [PowerShell]::Create()
[void]$fond.AddScript({
    param($etat, $port)
    $tour = 0
    try { $etat.apps = @(Get-StartApps -ErrorAction Stop | Sort-Object Name | ForEach-Object { @{ nom = [string]$_.Name; id = [string]$_.AppID } }) } catch { }
    $etat.pret = $true
    while ($true) {
        # Adresses et applis changent apres le demarrage du PC : on les relit de temps en temps
        if ($tour % 10 -eq 0 -or -not $etat.ips) {
            try { $etat.ips = @(Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway } | ForEach-Object { $_.IPv4Address } | ForEach-Object { [string]$_.IPAddress }) } catch { }
        }
        $tour++
        if ($etat.verifier -or $tour % 60 -eq 0) {
            # Le pare-feu laisse-t-il entrer l'iPad sur le reseau actuel ?
            if ($etat.verifier -and $etat.parefeu) { if (++$verifs -gt 30) { $etat.verifier = $false; $verifs = 0 } }
            try {
                $fw = New-Object -ComObject HNetCfg.FwPolicy2; $profil = $fw.CurrentProfileTypes; $exe = (Get-Process -Id $PID).Path
                $oui = $false; $non = $false; $actif = $false
                foreach ($x in 1, 2, 4) { if (($profil -band $x) -and $fw.FirewallEnabled($x)) { $actif = $true } }
                foreach ($x in $fw.Rules) {
                    if ($x.Direction -ne 1 -or -not $x.Enabled -or -not ($x.Profiles -band $profil) -or -not $x.ApplicationName) { continue }
                    if ([Environment]::ExpandEnvironmentVariables($x.ApplicationName) -ne $exe -or (6, 256 -notcontains $x.Protocol)) { continue }
                    if ($x.LocalPorts -and $x.LocalPorts -ne '*' -and ($x.LocalPorts -split ',') -notcontains "$port") { continue }
                    if ($x.Action -eq 1) { $oui = $true } else { $non = $true }
                }
                $avant = $etat.parefeu
                if (-not $actif -or ($oui -and -not $non)) { $etat.parefeu = 'ouvert' } elseif ($non) { $etat.parefeu = 'bloque' } else { $etat.parefeu = 'absent' }
                if ($etat.parefeu -eq 'ouvert' -or -not $avant) { $etat.verifier = $false }
            } catch { $etat.parefeu = 'inconnu'; $etat.verifier = $false }
        }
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
        try {
            $n = Get-CimInstance Win32_PerfFormattedData_Tcpip_NetworkInterface -ErrorAction Stop
            $etat.descente = [long]($n | Measure-Object BytesReceivedPersec -Sum).Sum; $etat.montee = [long]($n | Measure-Object BytesSentPersec -Sum).Sum
            $etat.allume = [int]([DateTime]::Now - $m.LastBootUpTime).TotalMinutes
        } catch { }
        if ($tour % 10 -eq 1) {
            try {
                $bat = @(Get-CimInstance Win32_Battery -ErrorAction Stop)[0]
                if ($bat) { $etat.batterie = [int]$bat.EstimatedChargeRemaining; $etat.secteur = $bat.BatteryStatus -ne 1 } else { $etat.batterie = $null }
            } catch { }
        }
        try { $etat.disque = [int][Math]::Floor((New-Object IO.DriveInfo 'C').AvailableFreeSpace / 1GB) } catch { $etat.disque = $null }
        Start-Sleep -Milliseconds 2000
    }
}).AddArgument($etat).AddArgument($Port)
[void]$fond.BeginInvoke()

# ---------- Lancement a l'ouverture de la session Windows ----------
$fichierDemarrage = Join-Path $ici 'Demarrage.ps1'
$dossierDemarrage = [Environment]::GetFolderPath('Startup')
$raccourci = ''
if ($dossierDemarrage) { $raccourci = Join-Path $dossierDemarrage 'Stream Deck iPad.lnk' }
function Test-Demarrage { return [bool]($raccourci -and (Test-Path $raccourci)) }
# Lance Lancer.cmd sans fenetre, et le relance si le programme s'arrete sur une erreur
$codeDemarrage = @'
$env:SDK_DEMARRAGE = '1'; $env:SDK_CACHE = '1'
$ici = Split-Path -Parent $MyInvocation.MyCommand.Path
$arret = Join-Path $ici 'arret'
for ($n = 0; $n -lt 5; $n++) {
    Remove-Item -LiteralPath $arret -Force -ErrorAction SilentlyContinue
    $debut = [DateTime]::UtcNow
    Start-Process cmd.exe -ArgumentList '/d /c Lancer.cmd < nul' -WorkingDirectory $ici -WindowStyle Hidden -Wait
    if (Test-Path -LiteralPath $arret) { break }
    if (([DateTime]::UtcNow - $debut).TotalMinutes -gt 10) { $n = 0 }
    Start-Sleep -Seconds 5
}
'@
function Ecrire-Raccourci {
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut($raccourci)
    $l.TargetPath = Join-Path $PSHOME 'powershell.exe'
    $l.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$fichierDemarrage`""
    $l.WorkingDirectory = $ici; $l.WindowStyle = 7
    $l.Description = 'Stream Deck iPad'
    $l.Save()
}
function Regler-Demarrage([bool]$actif) {
    if (-not $raccourci) { throw 'Le dossier Demarrage de Windows est introuvable.' }
    if ($actif) {
        [IO.File]::WriteAllText($fichierDemarrage, $codeDemarrage, $utf8)
        Ecrire-Raccourci
    } elseif (Test-Path $raccourci) { Remove-Item $raccourci -Force }
}
$fichierArret = Join-Path $ici 'arret'
function Marquer-Arret { try { [IO.File]::WriteAllText($fichierArret, '1') } catch { } }

# ---------- Pare-feu : une autorisation, une seule fois ----------
function Autoriser-PareFeu {
    $exe = (Get-Process -Id $PID).Path.Replace("'", "''")
    $c = "Get-NetFirewallApplicationFilter -Program '$exe' -ErrorAction SilentlyContinue | Get-NetFirewallRule | Where-Object { `$_.Direction -eq 'Inbound' -and `$_.Action -eq 'Block' } | Disable-NetFirewallRule; " +
        "Remove-NetFirewallRule -DisplayName 'Stream Deck iPad' -ErrorAction SilentlyContinue; " +
        "New-NetFirewallRule -DisplayName 'Stream Deck iPad' -Direction Inbound -Protocol TCP -LocalPort $Port -Program '$exe' -RemoteAddress LocalSubnet -Profile Any -Action Allow"
    $code = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($c))
    # Windows demande l'accord de la personne. Lance a part, pour ne pas bloquer les touches pendant ce temps.
    $lance = "Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile -EncodedCommand $code'"
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($lance)))"
    $etat.verifier = $true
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
        for ($n = 0; $n -lt 8; $n++) {
            $d = $etat.demande
            if ($null -ne $d) {
                $etat.demande = $null
                try { [void](Attendre ($choix.TryChangePlaybackPositionAsync([long]($d * 10000000))) ([bool])) } catch { }
                break
            }
            Start-Sleep -Milliseconds 100
        }
    }
    #FIN-MEDIA
}).AddArgument($etat)
[void]$ecouteMedia.BeginInvoke()

# ---------- Texte envoye par l'iPad ----------
function Copier-Texte([string]$t) {
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Clipboard]::SetDataObject(($t -replace "`r?`n", "`r`n"), $true, 5, 50)
}

# ---------- Serveur ----------
function Envoyer($client, [string]$statut, [string]$type, [byte[]]$b, [string]$plus = '') {
    $t = "HTTP/1.1 $statut`r`nContent-Type: $type`r`nContent-Length: $($b.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nX-Frame-Options: DENY`r`nReferrer-Policy: no-referrer`r`n${plus}Connection: close`r`n`r`n"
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
        'GET /ping'      { Envoyer $client '200 OK' 'text/plain' $utf8.GetBytes('streamdeck') "Access-Control-Allow-Origin: *`r`n"; return }
        'GET /modeles.json' { Repondre-Fichier $client 'application/json; charset=utf-8' 'touches-depart.json'; return }
        'GET /qr.js'     { Repondre-Fichier $client 'text/javascript; charset=utf-8' 'qr.js'; return }
        'GET /icone.png' { Repondre-Fichier $client 'image/png' 'icone.png'; return }
    }
    if ($params -cnotmatch '[?&]k=([a-z0-9]+)(&|\z)' -or $Matches[1] -cne $cle) {
        Repondre $client '403 Forbidden' 'text/plain' 'Adresse incomplète ou ancienne : scanne le code affiché sur le PC.'; return
    }
    if ('GET /editer', 'GET /infos', 'POST /config', 'GET /deezer/lien', 'POST /demarrage', 'POST /parefeu', 'GET /diagnostic' -ccontains $route) {
        if (-not [Net.IPAddress]::IsLoopback($client.Client.RemoteEndPoint.Address)) {
            Repondre $client '403 Forbidden' 'text/plain' 'Les touches se modifient seulement depuis le PC.'; return
        }
    }
    switch -CaseSensitive ($route) {
        'GET /'       { Repondre-Fichier $client 'text/html; charset=utf-8' 'page.html'; return }
        'GET /editer' { Repondre-Fichier $client 'text/html; charset=utf-8' 'page.html'; return }
        'GET /config' { Repondre $client '200 OK' 'application/json' $script:configTexte; return }
        'GET /etat'   {
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -InputObject @{ cpu = $etat.cpu; ram = $etat.ram; gpu = $etat.gpu; disque = $etat.disque; version = $script:version; app = $app; media = $etat.media; numero = $numero; maj = $maj.prete; volume = $etat.volume; muet = $etat.muet; micro = $etat.micro; montee = $etat.montee; descente = $etat.descente; batterie = $etat.batterie; secteur = $etat.secteur; allume = $etat.allume; clip = @{ n = $clip.n; ok = $clip.ok; texte = $clip.texte }; pc = $env:COMPUTERNAME; devant = (Lire-Devant) }); return
        }
        'GET /infos'  {
            $sorties = @()
            try { $sorties = @([Sdk.Audio]::Lister() | ForEach-Object { @{ id = $_.Id; nom = $_.Nom } }) } catch { }
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -Depth 4 -InputObject @{ apps = @($etat.apps); adresses = @($etat.ips | Where-Object { $_ } | ForEach-Object { "http://${_}:$Port/?k=$cle" }); demarrage = (Test-Demarrage); parefeu = $etat.parefeu; fixe = "http://$($env:COMPUTERNAME.ToLowerInvariant()).local:$Port/?k=$cle"; son = $sonOk; sorties = @($sorties); pret = $etat.pret }); return
        }
        'POST /demarrage' {
            try { Regler-Demarrage ((Lire-Param $params 'actif') -eq '1'); Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' "Réglage impossible : $($_.Exception.Message)" }
            return
        }
        'POST /parefeu' {
            try { Autoriser-PareFeu; Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' "Autorisation impossible : $($_.Exception.Message)" }
            return
        }
        'GET /diagnostic' {
            $w = $null; try { $w = Get-CimInstance Win32_OperatingSystem } catch { }
            $l = @("Stream Deck iPad, version $numero", "$($w.Caption) $($w.Version), PowerShell $($PSVersionTable.PSVersion)",
                "Pare-feu : $($etat.parefeu). Son precis : $sonOk (volume $($etat.volume), micro $($etat.micro)). Lancement avec Windows : $(Test-Demarrage), sans fenetre : $cache.",
                "Reseaux : $(@($etat.ips).Count). Applis : $(@($etat.apps).Count). Deezer installe : $([bool](Trouver-App 'Deezer*')). Derniere relance Deezer : $($etat.relance).",
                "Musique : $(if ($etat.media) { 'detectee, joue = ' + $etat.media.joue } else { 'aucune' }). Mise a jour : prete = $($maj.prete), erreur = $($maj.erreur)", '--- Journal')
            # Ou sont les lanceurs : de quoi comprendre a distance pourquoi l'un d'eux n'est pas trouve
            try {
                $jeux.quand = [DateTime]::MinValue; Lire-Jeux
                $z = foreach ($n in 'steam', 'epic', 'xbox') { "${n} : programme [$(Trouver-Lanceur $n)], $(@($jeux.liste | Where-Object { $_.lanceur -eq $n }).Count) jeux" }
                $l = @($l | Select-Object -SkipLast 1) + @("Lanceurs : $($z -join ' ; '). Dossiers Epic : $(@(Dossiers-Epic) -join ', ')", '--- Journal')
            } catch { $l += "Lanceurs : $($_.Exception.Message)" }
            if (Test-Path $fichierJournal) { $l += @([IO.File]::ReadAllLines($fichierJournal, $utf8) | Select-Object -Last 60) }
            Repondre $client '200 OK' 'text/plain' (($l -join "`n").Replace($cle, '***')); return
        }
        'GET /son' {
            $applis = @(); $sorties = @()
            if ($sonOk) {
                Lire-Son
                try {
                    $sorties = @([Sdk.Audio]::Lister() | ForEach-Object { @{ id = $_.Id; nom = $_.Nom; defaut = $_.Defaut } })
                    $vus = @{}
                    foreach ($a in [Sdk.Audio]::Applis()) {
                        $q = Get-Process -Id $a.Pid -ErrorAction SilentlyContinue; if (-not $q) { continue }
                        if ($vus.ContainsKey($q.ProcessName)) { $x = $vus[$q.ProcessName]; if ($a.Joue) { $x.joue = $true; $x.volume = $a.Volume; $x.muet = $a.Muet }; continue }
                        $n = ''; try { $n = [string]$q.MainModule.FileVersionInfo.FileDescription } catch { }
                        if (-not $n) { $n = $q.ProcessName }
                        $vus[$q.ProcessName] = @{ id = $q.ProcessName; nom = $n; volume = $a.Volume; muet = $a.Muet; joue = $a.Joue }
                    }
                    $applis = @($vus.Values | Sort-Object { $_.nom })
                } catch { }
            }
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -Depth 4 -InputObject @{ disponible = $sonOk; volume = $etat.volume; muet = $etat.muet; micro = $etat.micro; sorties = @($sorties); applis = @($applis) }); return
        }
        'POST /son' {
            $qui = Lire-Param $params 'cible'; $v = Lire-Param $params 'volume'; $q = Lire-Param $params 'muet'
            if (-not $sonOk) { Repondre $client '500 Internal Server Error' 'text/plain' "Le réglage du son n'est pas disponible."; return }
            if (($v -and $v -notmatch '^\d{1,3}\z') -or ($q -and $q -notmatch '^[01]\z') -or (-not $v -and -not $q)) { Repondre $client '400 Bad Request' 'text/plain' 'Volume invalide.'; return }
            try {
                if ($qui -ceq 'pc') {
                    if ($v) { [Sdk.Audio]::Regler(0, [int]$v); if (-not $q -and [int]$v -gt 0) { [Sdk.Audio]::Couper(0, $false) } }
                    if ($q) { [Sdk.Audio]::Couper(0, $q -eq '1') }
                    Lire-Son
                } else {
                    $ids = [int[]]@(Get-Process -Name ([Management.Automation.WildcardPattern]::Escape($qui)) -ErrorAction Stop | ForEach-Object Id)
                    $n = -1; if ($v) { $n = [int]$v }
                    [Sdk.Audio]::ReglerAppli($ids, $n, $q -eq '1')
                }
                Repondre $client '200 OK' 'text/plain' 'ok'
            } catch { Repondre $client '500 Internal Server Error' 'text/plain' "Volume non changé : $($_.Exception.Message)" }
            return
        }
        'GET /jeux' {
            Lire-Jeux
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -Depth 4 -InputObject @{ presents = $jeux.presents; jeux = @($jeux.liste | ForEach-Object { @{ id = $_.id; nom = $_.nom; lanceur = $_.lanceur } }) }); return
        }
        'POST /jeu' {
            # Seul un jeu de la liste peut etre lance
            $j = Trouver-Jeu (Lire-Param $params 'id')
            if (-not $j) { Repondre $client '400 Bad Request' 'text/plain' 'Ce jeu n''est plus installé.'; return }
            try { Passer-Devant; Lancer-Jeu $j; Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Noter "Jeu $($j.nom) : $($_.Exception.Message)"; Repondre $client '500 Internal Server Error' 'text/plain' 'Le jeu n''a pas pu être lancé.' }
            return
        }
        'GET /image-jeu' {
            $j = Trouver-Jeu (Lire-Param $params 'id'); $o = $null
            if ($j) { try { $o = Image-Jeu $j } catch { } }
            if (-not $o) { Repondre $client '404 Not Found' 'text/plain' 'Pas d''image'; return }
            $t = 'image/jpeg'; if ($o[0] -eq 0x89) { $t = 'image/png' }
            Envoyer $client '200 OK' $t ([byte[]]$o); return
        }
        'GET /fenetres' {
            # Le titre d'une fenetre peut etre prive : il ne part que s'il faut distinguer deux fenetres de la meme appli
            $l = @(Lister-Fenetres); $n = @{}; foreach ($f in $l) { $n[$f.nom] = 1 + [int]$n[$f.nom] }
            $l = @($l | ForEach-Object { $t = ''; if ($n[$_.nom] -gt 1) { $t = $_.titre }; @{ id = $_.id; nom = $_.nom; titre = $t; processus = $_.processus; devant = $_.devant } })
            Repondre $client '200 OK' 'application/json' (ConvertTo-Json -Compress -Depth 3 -InputObject @{ fenetres = $l }); return
        }
        'POST /fenetre' {
            $v = Lire-Param $params 'id'
            if (-not $fenetresOk -or $v -notmatch '^-?\d{1,19}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Fenêtre invalide.'; return }
            $guet.fin = [DateTime]::MinValue
            try { Passer-Devant; [Sdk.Fenetres]::Montrer([long]$v); Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' "Fenêtre non affichée. Elle est peut-être fermée." }
            return
        }
        'POST /copier' {
            if (-not $corps -or $corps.Length -gt 20000) { Repondre $client '400 Bad Request' 'text/plain' 'Texte vide ou trop long.'; return }
            try { Copier-Texte $corps; Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Noter "Copie : $($_.Exception.Message)"; Repondre $client '500 Internal Server Error' 'text/plain' 'Le PC n''a pas pu copier le texte.' }
            return
        }
        'POST /sortie' {
            $script:retour = 'ok'
            try { Choisir-Sortie (Lire-Param $params 'id'); Repondre $client '200 OK' 'text/plain' $script:retour }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' $_.Exception.Message }
            return
        }
        'POST /position' {
            $v = Lire-Param $params 's'
            if ($v -notmatch '^\d{1,6}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Position invalide.'; return }
            $etat.demande = [int]$v; Repondre $client '200 OK' 'text/plain' 'ok'; return
        }
        'POST /minuteur-fini' {
            if ($zone) { try { $zone.ShowBalloonTip(8000, 'Minuteur terminé', 'Le minuteur de ton iPad est arrivé à zéro.', 'Info') } catch { } }
            Repondre $client '200 OK' 'text/plain' 'ok'; return
        }
        'POST /maj' {
            try { Installer-Maj; Repondre $client '200 OK' 'text/plain' 'ok' }
            catch { Repondre $client '500 Internal Server Error' 'text/plain' "Mise à jour impossible : $($_.Exception.Message)" }
            return
        }
        'GET /pochette' {
            $img = $etat.pochette
            if ($img) { Envoyer $client '200 OK' $etat.pochetteType $img } else { Repondre $client '404 Not Found' 'text/plain' 'Pas de pochette' }
            return
        }
        'GET /deezer/recherche' {
            $q = Lire-Param $params 'q'; $genre = Lire-Param $params 'genre'
            if (-not $q.Trim() -or $q.Length -gt 200 -or $genre -cnotmatch '^(track|album|playlist|artist)\z') { Repondre $client '400 Bad Request' 'text/plain' 'Recherche invalide.'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/search/${genre}?limit=40&q=$([Uri]::EscapeDataString($q))"); return
        }
        'GET /deezer/playlists' {
            $profil = [string]$script:config.deezer.profil
            if (-not $profil) { Repondre $client '200 OK' 'application/json' '{"data":[]}'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/user/$profil/playlists?limit=100"); return
        }
        'GET /deezer/tendances' { $script:differe = $web.GetByteArrayAsync("$apiDeezer/chart/0/tracks?limit=50"); return }
        'GET /deezer/artiste' {
            $id = Lire-Param $params 'id'
            if ($id -cnotmatch '^[0-9]{1,20}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Artiste invalide.'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/artist/$id/top?limit=50"); return
        }
        'POST /deezer/favori' {
            # Depuis l'iPad : ajoute ou retire une playlist ou un album de « Mes playlists », rien d'autre
            $genre = Lire-Param $params 'genre'; $id = Lire-Param $params 'id'; $nom = Lire-Param $params 'nom'
            try {
                if (-not $nom.Trim() -or $nom.Length -gt 60) { $nom = $nom.Substring(0, [Math]::Min(60, $nom.Length)); if (-not $nom.Trim()) { throw 'Nom manquant.' } }
                $c = $script:configTexte | ConvertFrom-Json
                $dz = $c.deezer; if (-not $dz) { $dz = [pscustomobject]@{ profil = ''; favoris = @() } }
                $reste = @($dz.favoris | Where-Object { $_ -and -not ($_.type -ceq $genre -and [string]$_.id -eq $id) })
                if ((Lire-Param $params 'oui') -eq '1') { $reste += [pscustomobject]@{ type = $genre; id = $id; nom = $nom } }
                $c | Add-Member -NotePropertyName deezer -NotePropertyValue ([pscustomobject]@{ profil = [string]$dz.profil; favoris = @($reste) }) -Force
                $t = ConvertTo-Json -InputObject $c -Depth 8
                [void](Verifier-Config $t); Garder-Touches $t; Adopter $t
                Repondre $client '200 OK' 'text/plain' 'ok'
            } catch { Repondre $client '400 Bad Request' 'text/plain' "Non enregistré : $($_.Exception.Message)" }
            return
        }
        'GET /deezer/contenu' {
            $genre = Lire-Param $params 'genre'; $id = Lire-Param $params 'id'
            if ($genre -cnotmatch '^(album|playlist)\z' -or $id -cnotmatch '^[0-9]{1,20}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Contenu invalide.'; return }
            $script:differe = $web.GetByteArrayAsync("$apiDeezer/$genre/$id/tracks?limit=200"); return
        }
        'POST /deezer/jouer' {
            $genre = Lire-Param $params 'genre'; $id = Lire-Param $params 'id'
            if ($genre -cnotmatch '^(track|album|playlist)\z' -or $id -cnotmatch '^[0-9]{1,20}\z') { Repondre $client '400 Bad Request' 'text/plain' 'Contenu invalide.'; return }
            try { Passer-Devant; Lancer-Deezer $genre $id } catch { Repondre $client '500 Internal Server Error' 'text/plain' "Deezer n'a pas pu s'ouvrir."; return }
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
                Garder-Touches $corps
                Adopter $corps
                Repondre $client '200 OK' 'text/plain' $script:version
            } catch { Repondre $client '400 Bad Request' 'text/plain' "Non enregistré : $($_.Exception.Message)" }
            return
        }
    }
    if ($route -cmatch '^GET /icone-app/([a-z0-9]+)\z') {
        $id = $Matches[1]; $appli = Lire-Param $params 'app'
        # L'editeur demande l'icone d'une appli ; l'iPad, celle d'une touche enregistree
        if ($id -ceq 'choix') { $a = @($etat.apps | Where-Object { $_.id -eq $appli })[0]; if ($a) { $appli = $a.id } else { $appli = '' } }
        else {
            $b = @($script:config.pages | ForEach-Object { $_.boutons } | Where-Object { $_ -and $_.id -ceq $id })[0]; $appli = ''
            if ($b -and $b.type -ceq 'app') { $appli = $b.valeur }
            elseif ($b -and $b.valeur -ceq 'deezer') { $appli = (Trouver-App 'Deezer*').id }
            elseif ($b -and $b.type -ceq 'commande' -and $applisJeu.ContainsKey($b.valeur)) { $appli = Trouver-Lanceur $b.valeur }
            elseif ($b -and $b.valeur -ceq 'vscode') { $appli = (Trouver-App 'Visual Studio Code*').id }
        }
        if ($appli -and -not $icones.ContainsKey($appli)) { try { $icones[$appli] = [Sdk.Outils]::Icone($appli, 96) } catch { $icones[$appli] = $null } }
        if ($appli -and $icones[$appli]) { Envoyer $client '200 OK' 'image/png' $icones[$appli] } else { Repondre $client '404 Not Found' 'text/plain' "Pas d'icone" }
        return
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
            catch { $guet.fin = [DateTime]::MinValue; Noter "Touche $($b.nom) : $($_.Exception.Message)"; Repondre $client '500 Internal Server Error' 'text/plain' $_.Exception.Message; return }
            Repondre $client '200 OK' 'text/plain' $script:retour; return
        }
    }
    Repondre $client '404 Not Found' 'text/plain' 'Introuvable'
}

$icones = @{}
$ecoute = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Any), $Port
$editeur = "http://127.0.0.1:$Port/editer?k=$cle"
try { $ecoute.Start() } catch {
    Write-Host "  Le Stream Deck tourne deja (port $Port)."
    if ($cache) { Marquer-Arret }
    if (-not $SansEditeur -and -not (Test-Path $temoin)) { Write-Host '  Sa page de reglage va s''ouvrir.'; try { Start-Process $editeur } catch { } }
    exit 1
}

# Le serveur ecoute : une mise a jour qui arrive ici a bien demarre
if (Test-Path $temoin) { Remove-Item $temoin -Force; Noter "Mise a jour installee : version $numero." }
[void]$chercheur.BeginInvoke()
# Active une seule fois ; ensuite, la case de la page de reglage decide
$dejaRegle = Join-Path $ici 'demarrage-regle'
try {
    if (-not (Test-Path $dejaRegle)) { Regler-Demarrage $true; [IO.File]::WriteAllText($dejaRegle, '1'); Write-Host '  Le Stream Deck se lancera avec Windows.' }
    elseif (Test-Demarrage) { Regler-Demarrage $true }
} catch { Noter "Lancement automatique non regle : $($_.Exception.Message)" }
$arrivee = [DateTime]::UtcNow

Write-Host ''
Write-Host '  Le Stream Deck tourne. Pour le regler ou connecter l''iPad, ouvre sur ce PC :'
Write-Host "     $editeur" -ForegroundColor Green
Write-Host ''
Write-Host '  Laisse cette fenetre ouverte (tu peux la reduire). La fermer arrete tout.'
if (-not $SansEditeur) { try { Start-Process $editeur } catch { } }

# ---------- Icone pres de l'horloge ----------
$zone = $null
try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $zone = New-Object Windows.Forms.NotifyIcon
    $img = New-Object Drawing.Bitmap (New-Object Drawing.Bitmap (Join-Path $ici 'icone.png')), 32, 32
    $zone.Icon = [Drawing.Icon]::FromHandle($img.GetHicon()); $zone.Text = 'Stream Deck iPad'
    $menu = New-Object Windows.Forms.ContextMenuStrip
    $menu.Items.Add('Régler les touches').add_Click({ try { Start-Process $editeur } catch { } })
    $menu.Items.Add('Relancer').add_Click({ $script:relancer = $true })
    $menu.Items.Add('Quitter').add_Click({ $script:quitter = $true })
    $zone.ContextMenuStrip = $menu
    $zone.add_MouseDoubleClick({ try { Start-Process $editeur } catch { } })
    $zone.Visible = $true
} catch { $zone = $null; if ($env:OS -eq 'Windows_NT') { Noter "Icone pres de l'horloge indisponible : $($_.Exception.Message)" } }
$script:quitter = $false
$sonLu = [DateTime]::MinValue
Noter "Demarrage, version $numero"

# Safari ouvre parfois des connexions vides : on ne lit que celles qui ont parle.
$attente = New-Object Collections.ArrayList
$tampon = New-Object byte[] 65536
$taches = New-Object Collections.ArrayList
$script:differe = $null; $retardSuite = $false
try {
    while (-not $script:relancer -and -not $script:quitter) {
        if ($zone) { [Windows.Forms.Application]::DoEvents() }
        if (([DateTime]::UtcNow - $sonLu).TotalSeconds -gt 1) { $sonLu = [DateTime]::UtcNow; Lire-Son }
        if ($fenetresOk) { try { Guetter-Fenetre } catch { $guet.fin = [DateTime]::MinValue } }
        try { Guetter-Clip } catch { $clip.fin = [DateTime]::MinValue }
        foreach ($e in @($afaire)) {
            if ([DateTime]::UtcNow -lt $e.quand) { break }
            # Une appli lente a s'ouvrir ne doit pas faire taper le texte dans la mauvaise fenetre
            if ('texte', 'raccourci' -ccontains $e.b.type -and [DateTime]::UtcNow -lt $guet.fin -and [DateTime]::UtcNow -lt $guet.retenir) { $retardSuite = $true; break }
            if ($retardSuite) { $retardSuite = $false; $d = [DateTime]::UtcNow.AddMilliseconds(500) - $e.quand; foreach ($x in $afaire) { $x.quand += $d }; break }
            $afaire.Remove($e)
            try { [void](Executer $e.b) } catch { $guet.fin = [DateTime]::MinValue; Noter "Suite, etape $($e.b.type) : $($_.Exception.Message)" }
        }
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
                            try { Traiter $a.client ($tete -split "`r`n")[0] $utf8.GetString($tout, $fin + 4, $long) }
                            catch [IO.IOException] { }
                            catch { Noter "Demande en erreur : $($_.Exception.Message)"; Repondre $a.client '500 Internal Server Error' 'text/plain' 'Erreur sur le PC, notée dans le journal.' }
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
                if ($d.tache.IsFaulted -or $d.tache.IsCanceled) { Repondre $d.client '502 Bad Gateway' 'text/plain' 'Deezer ne répond pas.' }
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
if ($zone) { $zone.Visible = $false; $zone.Dispose() }
if ($script:relancer) { [Environment]::Exit(42) }
Marquer-Arret
[Environment]::Exit(0)
