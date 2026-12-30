# Stream Deck iPad

Transforme un iPad en Stream Deck pour un PC Windows, par le Wi-Fi, sans rien installer.

1. Télécharger le dossier et l'extraire.
2. Double-cliquer sur `Lancer.cmd`.
3. Scanner le QR code avec l'iPad, connecté au même Wi-Fi.

Le programme cherche une nouvelle version dans ce dépôt au lancement, puis toutes les 30 minutes.
Si une version ne démarre pas, la précédente est remise. Les touches et la clé restent sur le PC.

Pour publier : modifier les fichiers, puis lancer `python publier.py . NUMERO` avec un numéro plus grand, et pousser le tout sur `main`.

Icônes : Lucide (ISC). QR code : qrcode-generator (MIT).
