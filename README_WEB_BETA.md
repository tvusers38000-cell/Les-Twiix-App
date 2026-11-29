# Les Twiix — bêta Safari

Cette version utilise la même application Flutter et le même projet Firebase que
les versions mobiles. Elle permet de tester l’accueil, les lives, les défis,
les sondages, les donateurs, les comptes et l’Arcade. Utiliser un compte de test
sans droits admin pour un premier essai : les actions atteignent les vraies données.

## Préparer la bêta

1. Dans Firebase, **Paramètres du projet → Vos applications → Web**, enregistrer
   ou sélectionner l’application Web du projet `les-twiix`.
2. Copier les valeurs de `firebaseConfig` dans un fichier JSON (clés et valeurs
   entre guillemets). Ne pas utiliser de clé de compte de service.
3. Compiler avec `flutter pub get` puis `flutter build web --release`, ou
   récupérer l’archive **Les-Twiix-Beta-Safari** du workflow et l’extraire dans
   `build/web`.
4. Depuis la racine du dépôt :

   ```sh
   python scripts/configure_web_beta.py chemin/vers/firebase-web.json
   firebase login
   firebase hosting:channel:deploy safari-beta --project les-twiix --config firebase.web-beta.json --expires 7d
   ```

Le canal Firebase fournit une URL temporaire accessible à toute personne qui
possède le lien. La commande ne remplace pas le site Hosting principal.
Si nécessaire, ajouter le domaine temporaire aux domaines autorisés dans
Firebase Authentication. Si App Check est imposé pour le projet, configurer
aussi son application Web avant d’ouvrir les accès.

## Essai sur l’iPhone

Ouvrir l’adresse dans Safari. Pour créer une icône, utiliser **Partager → Sur
l’écran d’accueil**, puis activer **Ouvrir comme app web** si proposé. Tester :

- Connexion, restauration après fermeture et progression du compte.
- Accueil, planning, liens, sondages et défis.
- Les deux jeux : lancement, volume, commandes tactiles et classement.
- Export d’un live à venir dans le calendrier, avec rappel 15 minutes avant.

La première bêta Web exporte un fichier calendrier ; les notifications mobiles
programmées, les points liés à leur activation et les push en arrière-plan ne
sont pas reproduits par ce mécanisme. Les versions Android et iOS gardent leur
fonctionnement habituel.
