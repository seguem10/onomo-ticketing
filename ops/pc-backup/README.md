# Sauvegarde nocturne vers le NAS

Chaque nuit, un PC du réseau copie sur le NAS :

- **la base complète** : tickets, comptes, base de connaissances, inventaire,
  maintenance, historique. Un fichier `.dump` est créé par jour dans
  `base\` ;
- **les fichiers joints** (facultatif) dans `fichiers\` : pièces jointes des
  tickets, images de l'assistant, photos de profil.

Les copies de plus de 30 jours sont supprimées, mais les 7 dernières sont
toujours gardées. Le fichier `DERNIERE-SAUVEGARDE.txt` à la racine du
dossier indique la date de la dernière copie réussie. Les journaux sont
dans `journaux\`.

La copie se fait avec le compte **`onomo_backup`**. Il peut **lire** toutes
les tables mais ne peut rien modifier.

## 1. Préparer le compte de sauvegarde (une fois)

La migration `20261201090000_backup_reader.sql` crée le compte sans mot de
passe. Il ne peut donc pas se connecter tant que vous ne lui en donnez pas
un. Dans Supabase, ouvrez **SQL Editor** et exécutez :

```sql
alter role onomo_backup password 'un-mot-de-passe-long-et-unique';
```

Gardez ce mot de passe dans votre gestionnaire de mots de passe. Il ne sert
qu'à la sauvegarde.

## 2. Installer les outils sur le PC (une fois)

- **PostgreSQL 17, outils en ligne de commande** : ils fournissent
  `pg_dump` et `pg_restore`. Prenez l'installateur PostgreSQL 17 pour
  Windows, puis, à l'étape « Select Components », cochez uniquement
  **Command Line Tools**.
- **rclone** (facultatif, pour les fichiers joints) : `winget install Rclone.Rclone`.
  Ensuite :
  1. Dans Supabase, ouvrez **Storage > S3 Connection > New access key**.
  2. Lancez `rclone config` et créez un distant nommé **`onomo-storage`** :
     - type `s3`, fournisseur `Other` ;
     - l'endpoint et la région affichés par Supabase ;
     - les deux clés que vous venez de créer.

  Ces clés donnent accès à tous les fichiers. Ne les mettez nulle part
  ailleurs que dans rclone sur ce PC.

## 3. Installer la sauvegarde

Ouvrez PowerShell **avec le compte Windows qui exécutera la sauvegarde**,
dans ce dossier, puis lancez :

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-OnomoBackup.ps1
```

Le script vous demande :

- le dossier du NAS, par exemple `\\NAS\Sauvegardes\onomo-ticketing`.
  Le compte Windows doit pouvoir y écrire ;
- l'hôte et le port de la base : dans Supabase, bouton **Connect** >
  **Session pooler** ;
- l'utilisateur `onomo_backup.aljnwqrjplqvehctsdqj` et la base `postgres` ;
- le mot de passe du compte `onomo_backup`. Il est enregistré chiffré pour
  ce seul compte Windows, dans `C:\ProgramData\OnomoBackup` ;
- l'heure de la sauvegarde, par défaut 02:00.

Le script lance ensuite une première sauvegarde. S'il réussit, il crée la
tâche planifiée **« Onomo - Sauvegarde NAS »**.

- **PC éteint à l'heure prévue :** la sauvegarde démarre au prochain
  allumage.
- **Session Windows fermée :** pour que la sauvegarde tourne quand même,
  ouvrez le Planificateur de tâches > la tâche > Propriétés, cochez
  **« Exécuter même si l'utilisateur n'est pas connecté »**, puis saisissez
  le mot de passe Windows.

## 4. Vérifier

- Ouvrez `DERNIERE-SAUVEGARDE.txt` sur le NAS : la date doit être celle
  d'aujourd'hui ou d'hier.
- Dans le Planificateur de tâches, le « Résultat de la dernière
  exécution » doit être `0x0`. `0x1` veut dire échec : le motif est dans
  `journaux\` sur le NAS ou dans `C:\ProgramData\OnomoBackup\backup.log`.
- Une fois par mois, testez une restauration (étape 5) sur une base de
  test.

## 5. Restaurer

**Ne restaurez jamais directement sur la base de production sans l'avoir
décidé.**

Dans le cas courant, créez un nouveau projet Supabase (ou une base
PostgreSQL 17 de test), puis restaurez les schémas de l'application :

```powershell
pg_restore --host <hôte> --port 5432 --username postgres --dbname postgres `
  --schema public --schema private --no-owner --no-privileges `
  "\\NAS\Sauvegardes\onomo-ticketing\base\onomo-ticketing-AAAA-MM-JJ_HHmm.dump"
```

- Les comptes de connexion sont dans le schéma `auth` : ajoutez
  `--schema auth` seulement pour une restauration complète sur un projet
  vide.
- Pour voir ce que contient une copie :

  ```powershell
  pg_restore --list fichier.dump
  ```

- Pour remettre les fichiers joints, utilisez
  `rclone copy <dossier NAS>\fichiers\<bucket> onomo-storage:<bucket>`.

## Désactiver

- Sur le PC : supprimez la tâche planifiée et le dossier
  `C:\ProgramData\OnomoBackup`.
- Dans Supabase :

  ```sql
  alter role onomo_backup nologin;
  ```
