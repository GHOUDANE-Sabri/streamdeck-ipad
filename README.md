# Stream Deck iPad

Transforme un iPad en Stream Deck pour un PC Windows, par le Wi-Fi, sans rien installer.

1. Télécharger le dossier et l'extraire.
2. Double-cliquer sur `Lancer.cmd`.
3. Scanner le QR code avec l'iPad, connecté au même Wi-Fi.

Le programme cherche une nouvelle version dans ce dépôt au lancement, puis toutes les 30 minutes.
Si une version ne démarre pas, la précédente est remise. Les touches et la clé restent sur le PC.

Au premier lancement, il s'ajoute au démarrage de Windows (case à décocher dans la page de réglage). Il tourne alors sans fenêtre, avec une icône près de l'horloge.

Il sait lancer des applis, des sites et des raccourcis, écrire un texte, enchaîner plusieurs actions, compter un minuteur, piloter Deezer, régler le son du PC et de chaque appli, montrer l'activité du PC et ses fenêtres ouvertes, et y copier un texte. Une page peut s'afficher seule quand son appli passe devant.

Les essais tournent sur un vrai Windows à chaque envoi sur la branche `essais` (`essais/windows.ps1`).

Pour publier : modifier les fichiers, puis lancer `python publier.py . NUMERO` avec un numéro plus grand, et pousser le tout sur `main`.

Icônes : Lucide (ISC). QR code : qrcode-generator (MIT).
