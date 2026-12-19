# Brancher Star Express sur la base de données partagée

Une fois branché, les produits, les stocks, les commandes et les messages sont les mêmes sur tous les appareils. Un client qui commande sur son téléphone apparaît tout de suite dans votre espace Gestion, avec une alerte. L'espace Gestion est protégé par un e-mail et un mot de passe.

Comptez environ 15 minutes. Le service Supabase est gratuit pour démarrer.

## 1. Créer le projet Supabase
1. Allez sur https://supabase.com et créez un compte.
2. Cliquez sur **New project**. Nom : `star-express`. Choisissez un mot de passe de base de données (gardez-le de côté) et la région la plus proche (par exemple *West EU*).
3. Attendez une ou deux minutes que le projet soit prêt.

## 2. Créer les tables
1. Dans le menu de gauche, ouvrez **SQL Editor**, puis **New query**.
2. Ouvrez le fichier `supabase.sql`, copiez tout son contenu et collez-le.
3. Tout en bas du texte collé, remplacez `votre-email@exemple.com` par l'e-mail que vous utiliserez pour vous connecter à la Gestion.
4. Cliquez sur **Run**. Le message « Success » doit s'afficher.

## 3. Créer votre compte gérant
1. Menu **Authentication**, puis **Users**, puis **Add user** et **Create new user**.
2. Mettez le **même e-mail** qu'à l'étape 2 et un mot de passe solide. Cochez **Auto Confirm User**.
3. Par sécurité, ouvrez **Authentication**, puis **Sign In / Providers**, et désactivez **Allow new users to sign up**. Même si vous l'oubliez, seul l'e-mail inscrit à l'étape 2 a accès à la Gestion.

## 4. Coller les deux clés dans le site
1. Menu **Project Settings**, puis **API Keys** (ou **Data API**). Copiez :
   - l'adresse du projet (**Project URL**), du type `https://abcd1234.supabase.co` ;
   - la clé **publishable** (elle commence par `sb_publishable_`). Si vous ne voyez que l'ancienne clé **anon public**, elle marche aussi.
2. Ouvrez `star-express.html` avec un éditeur de texte (Bloc-notes, VS Code). Cherchez la ligne :
   `const SB_URL='',SB_KEY='';`
   et remplissez-la, par exemple :
   `const SB_URL='https://abcd1234.supabase.co',SB_KEY='sb_publishable_xxxxx';`
3. Enregistrez. N'utilisez **jamais** la clé *secret* ou *service_role* dans le site.

## 5. Premier démarrage
1. Ouvrez le site, puis **Espace gérant** en bas de page, et connectez-vous.
2. Dans **Gestion, Réglages**, la ligne « Base de données » doit dire « Connectée ».
3. Remplissez vos coordonnées et vos numéros Wave, Orange Money et Djamo, puis cliquez sur **Enregistrer**.
4. Pour repartir des produits de la version d'essai, cliquez sur **Envoyer les produits de la version d'essai**. Ensuite, **Retirer les exemples** supprime les produits d'exemple.
5. Faites un test : ouvrez le site sur un autre téléphone, passez une commande, elle doit apparaître dans Gestion.

## Bon à savoir
- Le panier de chaque client reste dans son téléphone. Tout le reste est dans la base.
- Les prix et le stock sont vérifiés par la base au moment de la commande. Un client ne peut ni changer un prix ni commander plus que le stock.
- Annuler une commande remet les quantités en stock.
- Sans les deux clés, le site reste en mode essai, comme avant.
- Le site doit être publié sur une vraie adresse (hébergement) pour que vos clients y accèdent. Ce sera la prochaine étape.

## 6. Activer l'espace client (une seule fois, 2 minutes)
L'espace client permet à vos clients de créer un compte avec **leur numéro de téléphone et un code à 4 chiffres** (ni e-mail, ni mot de passe). Leurs coordonnées et leurs adresses se remplissent toutes seules à chaque commande, ils suivent leurs commandes en direct et peuvent recommander en un geste.

1. Dans Supabase, ouvrez **SQL Editor**, puis **New query**.
2. Ouvrez le fichier `supabase-espace-client.sql`, copiez tout son contenu et collez-le.
3. Cliquez sur **Run**. Le message « Success » doit s'afficher.
4. Sur le site, ouvrez **Mon compte**, créez un compte de test et passez une commande : elle apparaît dans Gestion avec l'étiquette « Compte client ».

Tant que ce fichier n'est pas lancé, le site marche comme avant : la page Mon compte affiche « L'espace client arrive très bientôt » et les commandes sans compte fonctionnent normalement.

### Bon à savoir
- Vous n'avez rien à changer dans **Authentication** : les comptes clients sont séparés de votre compte gérant.
- Après 5 codes faux, le compte est bloqué 15 minutes, puis de plus en plus longtemps. Personne ne peut deviner un code en essayant au hasard.
- **Code oublié** : dans **Gestion, Clients**, cliquez sur « Donner un nouveau code », puis « Envoyer par WhatsApp ». Le client est déconnecté de ses anciens téléphones.
- Le client peut annuler lui-même une commande tant qu'elle n'est ni prête ni payée. Le stock revient tout seul.
- La position GPS enregistrée par le client apparaît dans Gestion (« Voir la position GPS ») et dans le message WhatsApp de la commande.
